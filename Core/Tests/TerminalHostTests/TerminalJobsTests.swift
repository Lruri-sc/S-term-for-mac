import XCTest
@testable import TerminalHost

/// 关窗前问的那句话里列哪些程序、新窗口从哪个目录开始。用真实的 zsh 跑
final class TerminalJobsTests: XCTestCase {
    private lazy var home = temporaryHome()
    private var output = ""
    private var session: ShellSession!

    override func setUp() {
        home.write("PROMPT='ready> '\n", to: ".zshrc")
        session = ShellSession(appVersion: "1.0.0", shell: "/bin/zsh", homeDirectory: home.path)
        session.onOutput = { [unowned self] in output += text($0) }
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
        XCTAssertTrue(wait { home.read("started") != nil && session.currentDirectory != nil })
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
        type("(trap '' HUP; sleep 1) & exit")
        type("exit")
        XCTAssertTrue(wait { session.currentDirectory == nil })
        XCTAssertEqual(session.runningPrograms, [])
    }

    // MARK: 当前目录

    func testDirectoryFollowsTheShell() {
        XCTAssertEqual(session.currentDirectory, realHome)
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
