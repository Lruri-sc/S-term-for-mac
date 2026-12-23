import CryptoKit
import XCTest
@testable import TerminalHost

/// 都用真实的 shell 跑。期望值里注明"node-pty"的，是同样的命令在原版的 node-pty 1.1.0 上量到的。
final class PTYProcessTests: XCTestCase {
    /// 跑一条 /bin/sh 命令并收集输出
    private final class Run {
        let process: PTYProcess
        var output: [UInt32] = []
        var statuses: [PTYProcess.ExitStatus] = []
        var text: String { TerminalHostTests.text(output) }
        var hasExited: Bool { !statuses.isEmpty }

        init(_ script: String, executable: String = "/bin/sh", arguments: [String]? = nil, directory: String = "/", columns: Int = 80, rows: Int = 30) throws {
            process = try PTYProcess(executable: executable, arguments: arguments ?? ["-c", script],
                                     environment: ShellEnvironment(inherited: [], homeDirectory: "/", appVersion: "1.0.0"),
                                     directories: [directory], columns: columns, rows: rows)
            process.onOutput = { [unowned self] in output += $0 }
            process.onExit = { [unowned self] in statuses.append($0) }
        }
    }

    private func finished(_ run: Run, within seconds: Double = 10, file: StaticString = #filePath, line: UInt = #line) -> Run {
        XCTAssertTrue(wait(upTo: seconds) { run.hasExited }, "没有等到退出事件", file: file, line: line)
        return run
    }

    private func openDescriptors() -> Set<Int32> {
        Set((0..<Int32(getdtablesize())).prefix(4096).filter { fcntl($0, F_GETFD) != -1 })
    }

    /// 本进程名下还没收的子进程（活着的或僵尸）
    private func hasChildren() -> Bool {
        var info = siginfo_t()
        return waitid(P_ALL, 0, &info, WEXITED | WNOHANG | WNOWAIT) == 0
    }

    // MARK: 退出

    func testExitStatus() throws {
        XCTAssertEqual(finished(try Run("exit 0")).statuses, [.init(exitCode: 0, signal: 0)])
        XCTAssertEqual(finished(try Run("exit 3")).statuses, [.init(exitCode: 3, signal: 0)])
        XCTAssertEqual(finished(try Run("kill -9 $$")).statuses, [.init(exitCode: 0, signal: 9)])       // node-pty: 0 / 9
        XCTAssertEqual(finished(try Run("kill -TERM $$")).statuses, [.init(exitCode: 0, signal: 15)])
    }

    /// 起不来的时候不抛错，表现为退出码 1、没有输出（node-pty 同）
    func testLaunchFailuresLookLikeExitCodeOne() throws {
        for run in [try Run("", executable: "/nonexistent"), try Run("", executable: "/etc/hosts"), try Run("echo hi", directory: "/nonexistent")] {
            XCTAssertEqual(finished(run).statuses, [.init(exitCode: 1, signal: 0)])
            XCTAssertEqual(run.text, "")
        }
    }

    /// 没有 #! 的脚本：execvp 会交给 /bin/sh
    func testScriptWithoutInterpreterLine() throws {
        let home = temporaryHome()
        home.write("echo \"ran $1\"\n", to: "script")
        chmod(home.path + "/script", 0o755)
        XCTAssertEqual(finished(try Run("", executable: home.path + "/script", arguments: ["--login"])).text, "ran --login\r\n")
    }

    /// 名字里没有 "/" 的到 PATH 里找，argv[0] 还是原来的写法（node-pty 同）
    func testProgramNameWithoutSlashIsLookedUpInPath() throws {
        XCTAssertEqual(finished(try Run("echo $0", executable: "sh")).text, "sh\r\n")
        XCTAssertEqual(finished(try Run("", executable: "no-such-program")).statuses, [.init(exitCode: 1, signal: 0)])
    }

    /// 起始目录是空串（$HOME 被设成空）时留在当前目录（node-pty 同）
    func testEmptyDirectoryMeansCurrentDirectory() throws {
        XCTAssertEqual(finished(try Run("/bin/pwd", directory: "")).text, FileManager.default.currentDirectoryPath + "\r\n")
    }

    /// 退出事件排在全部输出之后；末尾没写完的半个字符也要交出来
    func testExitComesAfterAllOutput() throws {
        for _ in 0..<20 {
            let run = try Run("printf 'a\\344\\270'; exit 7")
            var outputAtExit = ""
            run.process.onExit = { [unowned run] in outputAtExit = run.text; run.statuses.append($0) }
            XCTAssertEqual(finished(run).statuses, [.init(exitCode: 7, signal: 0)])
            XCTAssertEqual(outputAtExit, "a\u{FFFD}")
        }
    }

    /// 进程一起来就退，快到监听退出的事件源还没装好（机器忙的时候会这样）。系统马上补报一个"已退出"，
    /// 其实它还在等输出被读完才能真的退掉：这时得接着读，光等它就谁也等不到谁
    func testProcessThatExitsBeforeItIsWatched() throws {
        for _ in 0..<3 {
            let terminal = try PseudoTerminal(columns: 80, rows: 30)
            let pid = try terminal.spawn("/bin/sh", arguments: ["-c", "echo hi; exit 3"], environment: ShellEnvironment(inherited: [], homeDirectory: "/", appVersion: "1.0.0"), directories: ["/"])
            Thread.sleep(forTimeInterval: 0.2)
            var output: [UInt32] = [], statuses: [PTYProcess.ExitStatus] = []
            let channel = PTYChannel(terminal: terminal, pid: pid, onOutput: { output += $0 }, onExit: { statuses.append($0) })
            XCTAssertTrue(wait(upTo: 5) { !statuses.isEmpty }, "没有等到退出事件")
            XCTAssertEqual(text(output), "hi\r\n")
            XCTAssertEqual(statuses, [.init(exitCode: 3, signal: 0)])
            withExtendedLifetime(channel) {}
        }
    }

    /// shell 退出后留在后台、还占着终端的进程不能拖住退出事件
    func testBackgroundProcessDoesNotDelayExit() throws {
        // 终端一断开 echo 就会失败，后台那个随即退出，不会留在机器上空转
        let run = try Run("(trap '' HUP; while echo tick; do sleep 0.05; done) & sleep 0.2; exit 0")
        let start = Date()
        XCTAssertEqual(finished(run).statuses.count, 1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    // MARK: 终端的初始状态

    func testTerminalAttributesMatchNodePty() throws {
        let settings = finished(try Run("stty -g")).text
        // 原版的 node-pty 拉起的 shell 里 `stty -g` 的输出
        XCTAssertEqual(settings, "gfmt1:cflag=4b00:iflag=6b02:lflag=5cf:oflag=3:discard=f:dsusp=19:eof=4:eol=ff:eol2=ff:erase=7f:intr=3:kill=15:lnext=16:min=1:quit=1c:reprint=12:start=11:status=14:stop=13:susp=1a:time=0:werase=17:ispeed=38400:ospeed=38400\r\n")
    }

    /// 用 zsh 而不是 sh 量：sh（bash）没有控制终端时会自己补一个，看不出问题；zsh 不会，没有就没有作业控制
    func testControllingTerminalAndProcessGroup() throws {
        let script = "tty; echo hi >/dev/tty; ps -o pid=,pgid=,tpgid= -p $$; pwd; umask; stty size; for n in 3 4 5 6 7 8 9; do [ -e /dev/fd/$n ] && echo leaked $n; done; echo end"
        let lines = finished(try Run("", executable: "/bin/zsh", arguments: ["-f", "-c", script], directory: "/usr", columns: 123, rows: 45))
            .text.components(separatedBy: "\r\n")
        XCTAssertTrue(lines[0].hasPrefix("/dev/ttys"), lines[0])
        XCTAssertEqual(lines[1], "hi")
        let ids = lines[2].split(separator: " ")
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(Set(ids).count, 1, "shell 应该是进程组长，并且在前台：\(lines[2])")
        XCTAssertEqual(lines[3...], ["/usr", "022", "45 123", "end", ""], "除了 0/1/2 不该继承到别的 fd")
    }

    func testInterruptKeyReachesForegroundJob() throws {
        let run = try Run("", executable: "/bin/zsh", arguments: ["-f", "-c", "trap 'echo interrupted; exit 9' INT; echo ready; sleep 30"])
        XCTAssertTrue(wait { run.text.contains("ready") })
        wait(upTo: 0.2) { false }                                   // 等 sleep 真的跑起来；正赶上 fork 的话 zsh 自己会把这个信号压后
        run.process.write([3])
        XCTAssertEqual(finished(run, within: 3).statuses, [.init(exitCode: 9, signal: 0)])
        XCTAssertTrue(run.text.contains("^Cinterrupted"), run.text)
    }

    func testSignalsAreReset() throws {
        signal(SIGUSR1, SIG_IGN)
        defer { signal(SIGUSR1, SIG_DFL) }
        XCTAssertEqual(finished(try Run("kill -USR1 $$; echo survived")).statuses, [.init(exitCode: 0, signal: SIGUSR1)])
    }

    func testDescriptorLimitIsRaised() throws {
        let limits = finished(try Run("ulimit -n; ulimit -Hn")).text.components(separatedBy: "\r\n")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(Int(limits[0])), min(1_048_575, Int(limits[1]) ?? .max))
    }

    // MARK: 尺寸和信号

    func testResizeTakesEffectImmediatelyAndSignals() throws {
        let run = try Run("trap 'stty size' WINCH; echo ready; while :; do sleep 0.02; done")
        XCTAssertTrue(wait { run.text.contains("ready\r\n") })
        run.process.resize(columns: 100, rows: 40)
        XCTAssertTrue(wait { run.text.contains("40 100\r\n") }, run.text)
        run.process.resize(columns: 69, rows: 16)
        XCTAssertTrue(wait { run.text.contains("16 69\r\n") }, run.text)
    }

    func testTerminateSendsHangup() throws {
        let home = temporaryHome()
        let run = try Run("trap 'echo hup > \(home.path)/signal; exit' HUP; echo ready; while :; do sleep 0.02; done")
        XCTAssertTrue(wait { run.text.contains("ready") })
        run.process.terminate()
        XCTAssertTrue(wait { home.read("signal") == "hup\n" })
        XCTAssertTrue(wait { !self.hasChildren() })
        XCTAssertFalse(run.hasExited, "terminate 之后不该再有回调")
    }

    /// 窗口关了、对象也释放了，进程却不肯退还在拼命输出：后台要继续读空它，等它自己退了再收尾
    func testStubbornProcessIsDrainedAndReaped() throws {
        let home = temporaryHome()
        let before = openDescriptors()
        try autoreleasepool {
            let run = try Run("trap '' HUP; echo ready; sleep 0.2; seq 1 300000; echo done > \(home.path)/finished")
            XCTAssertTrue(wait { run.text.contains("ready") })
        }
        XCTAssertTrue(wait { home.read("finished") == "done\n" }, "输出没人读，进程卡住了")
        XCTAssertTrue(wait { !self.hasChildren() })
        XCTAssertTrue(wait { self.openDescriptors().subtracting(before).isEmpty })
    }

    /// 窗口刚开就关：SIGHUP 发到时，子进程可能还没换成 shell，用的还是 app 的信号处理函数
    func testTerminateRightAfterLaunch() throws {
        signal(SIGHUP) { signal($0, SIG_DFL) }                      // 和 TerminationSignals 装的一样
        defer { signal(SIGHUP, SIG_DFL) }
        for _ in 0..<100 { try Run("exec sleep 100").process.terminate() }
        XCTAssertTrue(wait { !self.hasChildren() }, "有 shell 没收到挂断信号")
    }

    /// 输出被 Ctrl+S 停住时关窗：shell 退出前要等输出排空，得有人放行
    func testTerminateReleasesStoppedOutput() throws {
        let before = openDescriptors()
        let run = try Run("echo ready; while :; do echo 0123456789; done")
        XCTAssertTrue(wait { run.output.count > 100_000 })
        run.process.write([0x13])
        var count = -1
        XCTAssertTrue(wait { defer { count = run.output.count }; self.wait(upTo: 0.3) { false }; return run.output.count == count }, "输出没停下来")
        run.process.terminate()
        XCTAssertTrue(wait { !self.hasChildren() }, "shell 卡住了")
        XCTAssertTrue(wait { self.openDescriptors().subtracting(before).isEmpty })
    }

    // MARK: 数据量
    // 下面都先关掉终端的换行转换：输出队列恰好写满时，macOS 内核会把一个换行写成 \r\r\n，逐字节比不了

    func testTenMegabytesOfOutputArriveIntactWhileMainThreadIsBusy() throws {
        let count = 1_500_000
        let run = try Run("stty -opost; seq -f %.0f 1 \(count)")
        let before = memoryFootprint()
        Thread.sleep(forTimeInterval: 1)                            // 主线程卡住一秒：后台只能攒到上限为止
        XCTAssertLessThan(memoryFootprint() - before, 24 << 20)
        _ = finished(run, within: 60)
        XCTAssertEqual(run.statuses, [.init(exitCode: 0, signal: 0)])
        var expected: [UInt32] = []
        for number in 1...count { expected += String(number).utf8.map(UInt32.init); expected.append(10) }
        XCTAssertGreaterThan(expected.count, 10_000_000)
        XCTAssertTrue(run.output == expected, "收到 \(run.output.count) 个码点，应为 \(expected.count)")
    }

    /// 进程写完就退、主线程却一直没空取：内核里剩下的那点也不能丢
    func testOutputSurvivesExitDuringLongStall() throws {
        let run = try Run("stty -opost; seq 1 400000; printf tail")
        Thread.sleep(forTimeInterval: 2)
        _ = finished(run, within: 30)
        XCTAssertTrue(run.text.hasSuffix("\n400000\ntail"), String(run.text.suffix(40)))
    }

    func testOneMegabytePasteArrivesIntact() throws {
        var generator = SystemRandomNumberGenerator()
        let paste = (0..<1 << 20).map { _ in UInt8.random(in: 0...255, using: &generator) }
        let run = try Run("stty raw -echo; echo ready; head -c \(paste.count) | shasum -a 256")
        XCTAssertTrue(wait { run.text.contains("ready\n") })
        let start = Date()
        for piece in stride(from: 0, to: paste.count, by: 70_000) { run.process.write(Array(paste[piece..<min(piece + 70_000, paste.count)])) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.1, "写入不该卡住主线程")
        XCTAssertEqual(finished(run, within: 60).statuses, [.init(exitCode: 0, signal: 0)])
        let digest = SHA256.hash(data: paste).map { String(format: "%02x", $0) }.joined()
        XCTAssertTrue(run.text.contains(digest), run.text)
    }

    /// 程序不停地查询、却从来不读应答：应答攒到上限就不再加，用户敲的一个都不能丢
    func testUnreadRepliesStopPilingUp() throws {
        let home = temporaryHome()
        let run = try Run("stty raw -echo min 0 time 10; echo ready; while [ ! -e \(home.path)/go ]; do sleep 0.02; done; wc -c")
        XCTAssertTrue(wait { run.text.contains("ready\n") })
        let piece = [UInt8](repeating: 0x61, count: 1 << 16)
        for _ in 0..<64 { run.process.write(piece, isReply: true) }
        run.process.write(piece)
        for _ in 0..<64 { run.process.write(piece, isReply: true) }
        home.write("", to: "go")
        let count = Int(finished(run, within: 30).text.split(whereSeparator: \.isWhitespace).last ?? "") ?? 0
        XCTAssertGreaterThan(count, (1 << 20) + (1 << 16))
        XCTAssertLessThan(count, (1 << 20) + (4 << 16))
    }

    /// 用户贴的一大段还没被读走时，排在后面的应答也要送到
    func testReplyAfterLargePaste() throws {
        let home = temporaryHome(), paste = [UInt8](repeating: 0x61, count: 2 << 20), reply = Array("[reply]".utf8)
        let run = try Run("stty raw -echo; echo ready; while [ ! -e \(home.path)/go ]; do sleep 0.02; done; head -c \(paste.count + reply.count) | tail -c \(reply.count)")
        XCTAssertTrue(wait { run.text.contains("ready\n") })
        run.process.write(paste)
        run.process.write(reply, isReply: true)
        home.write("", to: "go")
        XCTAssertEqual(finished(run, within: 30).text, "ready\n[reply]")
    }

    /// 两个方向同时满负荷：写进去的全部原样回显出来
    func testFullDuplexEcho() throws {
        let paste = Array(repeating: Array("0123456789 abcdefghijklmnopqrstuvwxyz 中文😀\r".utf8), count: 6000).flatMap { $0 }
        let run = try Run("stty raw -echo; echo ready; head -c \(paste.count)")
        XCTAssertTrue(wait { run.text.contains("ready\n") })
        run.process.write(paste)
        _ = finished(run, within: 60)
        XCTAssertTrue(run.text == "ready\n" + String(decoding: paste, as: UTF8.self))
    }

    func testRepeatedSessionsLeakNothing() throws {
        _ = finished(try Run("exit 0"))
        XCTAssertTrue(wait { !self.hasChildren() })
        let before = openDescriptors()
        for round in 0..<100 {
            let run = try Run(round % 2 == 0 ? "echo hi" : "echo hi; exec sleep 100")
            XCTAssertTrue(wait { run.text == "hi\r\n" })
            if round % 2 == 0 { XCTAssertTrue(wait { run.hasExited }) } else { run.process.terminate() }
        }
        XCTAssertTrue(wait { !self.hasChildren() }, "有子进程没收")
        XCTAssertTrue(wait { self.openDescriptors().subtracting(before).isEmpty }, "漏了 fd：\(openDescriptors().subtracting(before))")
    }

    private func memoryFootprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }
}
