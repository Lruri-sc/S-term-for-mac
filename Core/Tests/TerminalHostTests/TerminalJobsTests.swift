import XCTest
@testable import TerminalHost

/// 关窗前问的那句话里列哪些程序、前台是不是 shell、新窗口从哪个目录开始。用真实的 zsh 跑
final class TerminalJobsTests: XCTestCase {
    private lazy var home = temporaryHome()
    private var output = ""
    private var session: ShellSession!
    /// 最近一次看到的前台
    private var foreground: ForegroundJob?

    override func setUp() {
        home.write("PROMPT='ready> '\n", to: ".zshrc")
        session = ShellSession(appVersion: "1.0.0", shell: "/bin/zsh", homeDirectory: home.path)
        session.onOutput = { [unowned self] in output += text($0) }
        session.onForeground = { [unowned self] in foreground = $0 }
        session.start(columns: 80, rows: 30)
        XCTAssertTrue(wait(upTo: 5) { output.contains("ready> ") }, output)
    }

    override func tearDown() { session = nil }

    private func type(_ line: String) { session.send(Array((line + "\r").utf8), fromUser: true) }

    /// 内核给的路径是解过符号链接的
    private var realHome: String {
        let path = realpath(home.path, nil)
        defer { free(path) }
        return String(cString: path!)
    }

    // MARK: 在跑的程序

    func testIdleShellHasNothingRunning() {
        XCTAssertEqual(session.runningPrograms, [])
    }

    /// 刚开的窗口，shell 的启动脚本还没跑完
    func testStartupScriptsDoNotCount() {
        home.write("touch ~/started; sleep 30\n", to: ".zshrc")
        session.start(columns: 80, rows: 30)
        XCTAssertTrue(wait { home.read("started") != nil })
        XCTAssertEqual(session.runningPrograms, [])
    }

    func testForegroundProgram() {
        type("sleep 30")
        XCTAssertTrue(wait { session.runningPrograms == ["sleep"] }, "\(session.runningPrograms)")
        session.send([3], fromUser: true)
        XCTAssertTrue(wait { session.runningPrograms.isEmpty }, "\(session.runningPrograms)")
    }

    /// 后台的、被 Ctrl+Z 停住的，关窗一样会结束；重名的只列一次
    func testBackgroundAndStoppedPrograms() {
        type("sleep 30 & sleep 31 &")
        type("cat")
        XCTAssertTrue(wait { session.runningPrograms == ["sleep", "cat"] }, "\(session.runningPrograms)")
        session.send([26], fromUser: true)
        XCTAssertTrue(wait { output.contains("suspended") }, output)
        XCTAssertEqual(session.runningPrograms, ["sleep", "cat"])
    }

    /// 从软链接启动的，列出来的是用户敲的名字
    func testNameIsTheOneTheUserTyped() throws {
        try FileManager.default.createSymbolicLink(atPath: home.path + "/llama-server", withDestinationPath: "/bin/sleep")
        type("~/llama-server 30")
        XCTAssertTrue(wait { session.runningPrograms == ["llama-server"] }, "\(session.runningPrograms)")
    }

    /// 名字长得离谱的，换成文件名
    func testOverlongNameFallsBackToTheFileName() {
        type("(exec -a \(String(repeating: "x", count: 65)) sleep 30)")
        XCTAssertTrue(wait { session.runningPrograms == ["sleep"] }, "\(session.runningPrograms)")
    }

    /// tmux 和 screen 里的东西关窗之后还在，不用问
    func testDetachableProgramsAreLeftOut() throws {
        try FileManager.default.createSymbolicLink(atPath: home.path + "/tmux", withDestinationPath: "/bin/sh")
        type("cat & ~/tmux -c 'echo > ~/started; read line'")
        XCTAssertTrue(wait { home.read("started") != nil }, output)
        XCTAssertTrue(wait { session.runningPrograms == ["cat"] }, "\(session.runningPrograms)")
    }

    func testNothingRunsAfterTheShellExits() {
        var isClosed = false
        session.onClose = { isClosed = true }
        type("(trap '' HUP; sleep 1) & exit")
        type("exit")
        XCTAssertTrue(wait { isClosed })
        XCTAssertEqual(session.runningPrograms, [])
    }

    /// 敲一条命令，看列出来的是什么，再让它退出
    private func assertRuns(_ command: String, _ programs: String..., line: UInt = #line) {
        type(command)
        XCTAssertTrue(wait(upTo: 5) { session.runningPrograms == programs }, "\(session.runningPrograms)\n\(output)", line: line)
        session.send([3], fromUser: true)
        XCTAssertTrue(wait(upTo: 5) { session.runningPrograms.isEmpty }, "\(session.runningPrograms)", line: line)
    }

    /// 脚本写脚本的名字，不写解释器的
    func testScriptsAreNamedAfterTheirFile() throws {
        for (name, text) in [("start.sh", "#!/bin/sh\nsleep 30; true"), ("my-server", "#!/usr/bin/perl\nsleep 30"), ("job.py", "read line")] {
            home.write(text, to: "bin/" + name)
            chmod(home.path + "/bin/" + name, 0o755)
        }
        // 只要名字像 python 就行，用 bash 冒充：它也认 -m，后面跟脚本
        try FileManager.default.createSymbolicLink(atPath: home.path + "/bin/Python3.12", withDestinationPath: "/bin/bash")
        assertRuns("bin/start.sh", "start.sh", "sleep")
        assertRuns("zsh ./bin/start.sh", "start.sh", "sleep")
        assertRuns("cd bin; ./my-server --port 80", "my-server")
        assertRuns("./Python3.12 job.py", "job.py")
        assertRuns("./Python3.12 -m job.py --verbose", "job.py")
        assertRuns("perl -e 'sleep 30' x", "perl")
        assertRuns("sh -c 'sleep 30; true'", "sh", "sleep")
    }

    // MARK: 前台是谁

    /// 后台的不算；命令退出之后，前台还是 shell
    func testForegroundJob() {
        func isShell() -> Bool { foreground.map { $0.group == $0.shell } ?? false }
        XCTAssertTrue(wait(upTo: 5) { isShell() })
        type("sleep 31 &")
        XCTAssertTrue(wait { session.runningPrograms == ["sleep"] })
        foreground = nil
        XCTAssertTrue(wait(upTo: 5) { isShell() }, "\(String(describing: foreground))")
        for command in ["sleep 30", "sleep 30 | cat", "(cd /; sleep 30)"] {
            type(command)
            XCTAssertTrue(wait(upTo: 5) { foreground != nil && !isShell() }, command)
            session.send([3], fromUser: true)
            XCTAssertTrue(wait(upTo: 5) { isShell() }, command)
        }
    }

    // MARK: 当前目录

    func testDirectoryBeforeTheFirstLook() {
        XCTAssertEqual(ShellSession(appVersion: "1", directory: "/usr/lib", homeDirectory: "/x").currentDirectory, "/usr/lib")
        XCTAssertEqual(ShellSession(appVersion: "1", homeDirectory: "/x").currentDirectory, "/x")
    }

    func testDirectoryFollowsTheShell() {
        XCTAssertTrue(wait { session.currentDirectory == realHome }, session.currentDirectory ?? "nil")
        type("cd /usr/share")
        XCTAssertTrue(wait { session.currentDirectory == "/usr/share" }, session.currentDirectory ?? "nil")
    }

    /// 程序自己换了目录（文件管理器、套着的 shell），用它的
    func testDirectoryOfTheForegroundProgram() {
        type("zsh -fc 'cd /usr/lib; sleep 30; true'")
        XCTAssertTrue(wait { session.currentDirectory == "/usr/lib" }, session.currentDirectory ?? "nil")
        session.send([3], fromUser: true)
        XCTAssertTrue(wait { session.currentDirectory == realHome }, session.currentDirectory ?? "nil")
    }
}
