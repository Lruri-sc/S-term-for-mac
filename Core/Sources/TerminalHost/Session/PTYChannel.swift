import Darwin
import Dispatch
import Foundation

/// `PTYProcess` 的后台一侧：读输出、写输入、等退出，都在 `queue` 上。
/// 事件源持有它，直到进程退出且输出读完才放手 —— 所以窗口关掉之后，不肯退的 shell 仍有人读空它的输出、替它收尸。
final class PTYChannel {
    /// 主线程来不及取，攒到这么多码点就停止读；内核的缓冲随之写满，输出的程序会自己停下来等
    private static let highWater = 1 << 20
    /// 取到剩这么多时接着读
    private static let lowWater = 1 << 18
    /// 一次最多交给主线程这么多，中间让键盘鼠标事件有机会插进来
    private static let deliveryLimit = 1 << 16
    /// 进程退出后，输出端静默这么久还没有"读完"的标志就不等了（和 node-pty 一样是 200 ms）
    private static let quietPeriod = DispatchTimeInterval.milliseconds(200)

    private let queue = DispatchQueue(label: "S-term.pty", qos: .userInteractive)
    private let terminal: PseudoTerminal
    private let pid: pid_t
    private let onOutput: ([UInt32]) -> Void
    private let onExit: (PTYProcess.ExitStatus) -> Void

    // 以下只在 queue 上碰
    private let reader: SwitchableSource
    private let writer: SwitchableSource
    private let exitWatcher: DispatchSourceProcess
    private var decoder = UTF8StreamDecoder()
    private var decoded: [UInt32] = []
    private var readBuffer = [UInt8](repeating: 0, count: deliveryLimit)
    private var bytesRead = 0
    private var outputEnded = false
    private var exitStatus: PTYProcess.ExitStatus?
    private var isFinished = false
    /// 还没写出去的输入，`outgoingStart` 之前的已经写掉了
    private var outgoing: [UInt8] = []
    private var outgoingStart = 0

    // 以下两边都碰，要拿着 lock
    private let lock = NSLock()
    private var pending: [[UInt32]] = []
    private var pendingCount = 0
    private var isDeliveryScheduled = false
    private var isReadingPaused = false
    private var deliverableExit: PTYProcess.ExitStatus?
    private var isAbandoned = false
    private var isReaped = false
    private var isClosed = false

    init(terminal: PseudoTerminal, pid: pid_t,
         onOutput: @escaping ([UInt32]) -> Void, onExit: @escaping (PTYProcess.ExitStatus) -> Void) {
        self.terminal = terminal
        self.pid = pid
        self.onOutput = onOutput
        self.onExit = onExit
        reader = SwitchableSource(DispatchSource.makeReadSource(fileDescriptor: terminal.master, queue: queue))
        writer = SwitchableSource(DispatchSource.makeWriteSource(fileDescriptor: terminal.master, queue: queue))
        exitWatcher = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)

        // 两个源都彻底停下来之后才能关 fd，否则可能监听到复用了同一个编号的别的文件
        let sources = DispatchGroup()
        for source in [reader, writer] {
            sources.enter()
            source.setCancelHandler { sources.leave() }
        }
        sources.notify(queue: queue) { terminal.closeBoth() }

        reader.setEventHandler { self.readAvailableOutput() }
        writer.setEventHandler { self.flushOutgoing() }
        exitWatcher.setEventHandler { self.processExited() }
        reader.isRunning = true
        exitWatcher.resume()
    }

    // MARK: 主线程一侧

    func write(_ bytes: [UInt8]) {
        queue.async {
            guard !self.isFinished, !bytes.isEmpty else { return }
            self.outgoing.append(contentsOf: bytes)
            self.flushOutgoing()
        }
    }

    func resize(columns: Int, rows: Int) {
        lock.lock()
        defer { lock.unlock() }
        if !isClosed { PseudoTerminal.setSize(of: terminal.master, columns: columns, rows: rows) }
    }

    /// 发 SIGHUP 并断开回调；输出照读，读到就丢
    func abandon() {
        lock.lock()
        isAbandoned = true
        pending = []
        pendingCount = 0
        if !isReaped { kill(pid, SIGHUP) }
        lock.unlock()
        queue.async { self.resumeReadingIfDrained() }
    }

    private func deliver() {
        lock.lock()
        let chunk = pending.isEmpty ? [] : pending.removeFirst()
        pendingCount -= chunk.count
        isDeliveryScheduled = !pending.isEmpty
        if isDeliveryScheduled { DispatchQueue.main.async { self.deliver() } }
        let wantsMore = isReadingPaused && pendingCount <= PTYChannel.lowWater
        let exit = isDeliveryScheduled || isAbandoned ? nil : deliverableExit
        lock.unlock()

        if wantsMore { queue.async { self.resumeReadingIfDrained() } }
        if !chunk.isEmpty { onOutput(chunk) }
        if let exit { onExit(exit) }
    }

    // MARK: 读

    private func readAvailableOutput() {
        var budget = PTYChannel.deliveryLimit                   // 源源不断有输出时，也要让写入和退出事件轮到
        while budget > 0 {
            let count = Darwin.read(terminal.master, &readBuffer, budget)
            if count > 0 {
                readBuffer.withUnsafeBytes { decoder.decode(UnsafeRawBufferPointer(rebasing: $0[..<count]), into: &decoded) }
                bytesRead += count
                budget -= count
            } else if count < 0, errno == EINTR {
                continue
            } else {
                if count == 0 || errno != EAGAIN { outputEnded = true }
                break
            }
        }
        publishDecoded()
        if outputEnded {
            reader.cancel()
            if exitStatus != nil { finish() }
        }
    }

    /// 把解码好的交给主线程；攒得太多就先停止读
    private func publishDecoded() {
        lock.lock()
        defer { lock.unlock() }
        if !isAbandoned, !decoded.isEmpty {
            pendingCount += decoded.count
            if let last = pending.indices.last, pending[last].count + decoded.count <= PTYChannel.deliveryLimit {
                pending[last].append(contentsOf: decoded)
            } else {
                pending.append(decoded)
            }
            if pendingCount >= PTYChannel.highWater, !outputEnded {
                isReadingPaused = true
                reader.isRunning = false
            }
        }
        decoded.removeAll(keepingCapacity: true)
        scheduleDelivery()
    }

    /// 调用时要拿着 lock
    private func scheduleDelivery() {
        guard !isDeliveryScheduled, !isAbandoned, !pending.isEmpty || deliverableExit != nil else { return }
        isDeliveryScheduled = true
        DispatchQueue.main.async { self.deliver() }
    }

    private func resumeReadingIfDrained() {
        lock.lock()
        defer { lock.unlock() }
        guard isReadingPaused, pendingCount <= PTYChannel.lowWater else { return }
        isReadingPaused = false
        reader.isRunning = true
    }

    // MARK: 写

    private func flushOutgoing() {
        while outgoingStart < outgoing.count {
            let written = outgoing.withUnsafeBytes {
                Darwin.write(terminal.master, $0.baseAddress! + outgoingStart, $0.count - outgoingStart)
            }
            if written >= 0 {
                outgoingStart += written
            } else if errno == EAGAIN {
                writer.isRunning = true                         // 等对方读走一些
                return
            } else if errno != EINTR {
                break                                           // 对方已经没了，剩下的写给谁都没意义
            }
        }
        outgoing = []
        outgoingStart = 0
        writer.isRunning = false
    }

    // MARK: 退出

    private func processExited() {
        exitWatcher.cancel()
        exitStatus = reap()
        if outputEnded { finish() } else { waitForQuiet() }
    }

    private func reap() -> PTYProcess.ExitStatus {
        // 退出通知可能比"可以收尸"早一点。先不带锁地等到能收，再拿着锁收：
        // 收掉之后这个 pid 随时会分给别的进程，abandon() 不能再对它发信号。
        var info = siginfo_t()
        while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) != 0, errno == EINTR {}
        lock.lock()
        defer { lock.unlock() }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0, errno == EINTR {}
        isReaped = true
        let signal = status & 0x7F
        return PTYProcess.ExitStatus(exitCode: signal == 0 ? status >> 8 & 0xFF : 0, signal: signal)
    }

    /// 正常情况下 shell 一退出内核就会收回终端，马上读到结尾；收不回来的时候（会话首进程早就不是它了）靠静默判断
    private func waitForQuiet() {
        let mark = bytesRead
        queue.asyncAfter(deadline: .now() + PTYChannel.quietPeriod) {
            guard !self.isFinished else { return }
            if self.bytesRead == mark, self.reader.isRunning { self.finish() } else { self.waitForQuiet() }
        }
    }

    private func finish() {
        guard !isFinished else { return }
        isFinished = true
        outputEnded = true
        outgoing = []
        reader.cancel()
        writer.cancel()
        decoder.finish(into: &decoded)
        lock.lock()
        isClosed = true
        deliverableExit = exitStatus
        lock.unlock()
        publishDecoded()
    }
}

/// DispatchSource 的 suspend / resume 必须严格成对，停着的时候取消还会不触发取消回调；包一层，只留开关
private final class SwitchableSource {
    private let source: DispatchSourceProtocol
    private var isCancelled = false

    init(_ source: DispatchSourceProtocol) { self.source = source }

    var isRunning = false {
        didSet {
            guard isRunning != oldValue, !isCancelled else { return }
            if isRunning { source.resume() } else { source.suspend() }
        }
    }

    func setEventHandler(_ handler: @escaping () -> Void) { source.setEventHandler(handler: handler) }
    func setCancelHandler(_ handler: @escaping () -> Void) { source.setCancelHandler(handler: handler) }

    func cancel() {
        guard !isCancelled else { return }
        isRunning = true
        isCancelled = true
        source.cancel()
    }
}
