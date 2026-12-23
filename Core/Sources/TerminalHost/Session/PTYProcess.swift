import Darwin
import Dispatch

/// 一个跑在伪终端里的子进程（对应 node-pty 的 UnixTerminal）。
/// 在主线程上用，回调也都在主线程上；真正的读写在后台，主线程不会因为 PTY 堵住。
/// 释放时等于 `terminate()`。
public final class PTYProcess {
    /// 子进程怎么结束的：正常退出时 signal 为 0，被信号杀死时 exitCode 为 0
    public struct ExitStatus: Equatable {
        public let exitCode: Int32
        public let signal: Int32

        public init(exitCode: Int32, signal: Int32) {
            self.exitCode = exitCode
            self.signal = signal
        }
    }

    /// 解码后的输出（码点），按顺序到达
    public var onOutput: (([UInt32]) -> Void)?
    /// 进程退出，并且它的输出已经全部交给 `onOutput` 之后，恰好一次
    public var onExit: ((ExitStatus) -> Void)?

    private var channel: PTYChannel?

    /// 拉起 `executable`。工作目录是 `directories` 里第一个进得去的，空串是本进程的当前目录。
    /// 只有系统资源不够时才抛错；文件不存在、不可执行、目录进不去，都表现为进程以退出码 1 结束。
    public init(executable: String, arguments: [String], environment: ShellEnvironment, directories: [String],
                columns: Int, rows: Int) throws {
        _ = FileDescriptorLimit.raiseOnce
        let terminal = try PseudoTerminal(columns: columns, rows: rows)
        let pid: pid_t
        do {
            pid = try terminal.spawn(executable, arguments: arguments, environment: environment, directories: directories)
        } catch {
            terminal.closeBoth()
            throw error
        }
        channel = PTYChannel(terminal: terminal, pid: pid,
                             onOutput: { [weak self] in self?.onOutput?($0) },
                             onExit: { [weak self] in self?.onExit?($0) })
    }

    deinit { terminate() }

    /// 写给子进程，不会阻塞；对方来不及读时在后台排队，顺序不变。
    /// `isReply`：终端自动发的应答。对方一直不读的话，积压太多之后的会丢掉
    public func write(_ bytes: [UInt8], isReply: Bool = false) {
        channel?.write(bytes, isReply: isReply)
    }

    /// 改终端大小，立即生效
    public func resize(columns: Int, rows: Int) {
        channel?.resize(columns: columns, rows: rows)
    }

    /// 终端里除了这个进程，还在跑的程序。tmux 和 screen 不算，关掉终端不影响它们
    public var otherPrograms: [String] { channel?.programs ?? [] }

    /// 看一眼前台是谁，看完告诉 `completion`；那一刻没有人的话是 nil
    public func inspectForeground(_ completion: @escaping (ForegroundJob?) -> Void) { channel?.inspectForeground(completion) }

    /// 发 SIGHUP，之后不再有任何回调。进程不肯退也没关系：后台会一直读掉它的输出，等它真的退出再收尾。
    public func terminate() {
        onOutput = nil
        onExit = nil
        channel?.abandon()
        channel = nil
    }
}
