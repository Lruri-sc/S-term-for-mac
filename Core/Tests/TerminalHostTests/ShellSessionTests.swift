import XCTest
@testable import TerminalHost

/// 用真实的 shell 跑，$HOME 指到临时目录
final class ShellSessionTests: XCTestCase {
    private lazy var home = temporaryHome()
    private var output = ""
    private var closed = 0

    private func start(_ shell: String, in directory: String? = nil) -> ShellSession {
        let session = ShellSession(appVersion: "1.0.0", directory: directory, shell: shell, homeDirectory: home.path)
        session.onOutput = { [unowned self] in output += text($0) }
        session.onClose = { [unowned self] in closed += 1 }
        session.start(columns: 80, rows: 30)
        return session
    }

    /// 登录行在 start() 返回前就给出来了，排在 shell 的任何输出前面；shell 正常退出就关窗
    func testInteractiveShell() {
        home.write("PROMPT='ready> '\n", to: ".zshrc")
        let session = start("/bin/zsh")
        XCTAssertNotNil(output.range(of: #"^Last login: \w{3} \w{3} \d\d \d{4} \d\d:\d\d:\d\d on ttys\d{3}\r\n$"#, options: .regularExpression), output.debugDescription)
        XCTAssertTrue(wait { output.contains("ready> ") }, output)
        session.send(Array("print -r -- \"[$TERM_PROGRAM $PWD $+options[login] $COLUMNS×$LINES]\"\r".utf8), fromUser: true)
        XCTAssertTrue(wait { output.contains("[S-term \(home.path) 1 80×30]") }, output)
        session.resize(columns: 100, rows: 41)
        session.send(Array("print -r -- \"[$COLUMNS×$LINES]\"\r".utf8), fromUser: true)
        XCTAssertTrue(wait { output.contains("[100×41]") }, output)
        session.send(Array("exit\r".utf8), fromUser: true)
        XCTAssertTrue(wait { closed > 0 }, output)
        XCTAssertFalse(output.contains("Process exited"))
    }

    /// 从指定的目录开始，$PWD 也是那里；进不去就从家目录开始
    func testStartDirectory() {
        let shell = home.script("echo \"[$PWD] [$(/bin/pwd -P)]\"\n")
        let session = start(shell, in: "/usr/share")
        XCTAssertTrue(wait { closed == 1 })
        XCTAssertTrue(output.hasSuffix("\r\n[/usr/share] [/usr/share]\r\n"), output)
        withExtendedLifetime(session) {}
        for missing in [home.path + "/gone", home.path + "/script"] {
            output = ""
            closed = 0
            let session = start(shell, in: missing)
            XCTAssertTrue(wait { closed == 1 })
            XCTAssertNotNil(output.range(of: #"\[.*/\#((home.path as NSString).lastPathComponent)\]\r\n$"#, options: .regularExpression), output)
            withExtendedLifetime(session) {}
        }
    }

    func testShellGetsLoginArgument() {
        let shell = home.script("echo \"$0 $*\"\n")
        let session = start(shell)
        XCTAssertTrue(wait { closed == 1 })
        XCTAssertTrue(output.hasSuffix("\r\n\(shell) --login\r\n"), output)
        withExtendedLifetime(session) {}
    }

    /// 一个键都没敲、shell 就异常退出：窗口留着，好看清报错
    func testFailureBeforeTypingKeepsWindowOpen() {
        let session = start(home.script("echo broken; exit 3\n"))
        XCTAssertTrue(wait { output.contains("Press Cmd/Ctrl+N") })
        XCTAssertTrue(output.hasSuffix("broken\r\n\r\n[Process exited with code 3. Press Cmd/Ctrl+N for a new window.]\r\n"), output)
        XCTAssertEqual(closed, 0)
        withExtendedLifetime(session) {}
    }

    func testFailureAfterTypingClosesWindow() {
        let session = start(home.script("read line; exit 3\n"))
        session.send([], fromUser: true)                            // 空的不算敲过
        session.send(Array("x\r".utf8), fromUser: true)
        XCTAssertTrue(wait { closed == 1 })
        XCTAssertFalse(output.contains("Process exited"))
    }

    /// 引擎的自动应答不算用户敲键
    func testAutomaticRepliesAreNotTyping() {
        let session = start(home.script("read line; exit 3\n"))
        session.send(Array("x\r".utf8), fromUser: false)
        XCTAssertTrue(wait { output.contains("Process exited with code 3") })
        XCTAssertEqual(closed, 0)
    }

    /// 被信号杀掉也是异常退出，退出码按 node-pty 报 0
    func testKilledShellKeepsWindowOpen() {
        let session = start(home.script("kill -9 $$\n"))
        XCTAssertTrue(wait { output.contains("Process exited with code 0.") })
        XCTAssertEqual(closed, 0)
        withExtendedLifetime(session) {}
    }

    /// 关窗：shell 收到 SIGHUP，之后不再有回调
    func testEnd() {
        let session = start(home.script("trap 'echo bye; echo hup > \"$HOME/signal\"; exit 1' HUP; echo ready; while :; do sleep 0.02; done\n"))
        XCTAssertTrue(wait { output.contains("ready") })
        session.end()
        XCTAssertTrue(wait { home.read("signal") == "hup\n" })
        wait(upTo: 0.3) { false }
        XCTAssertTrue(output.hasSuffix("ready\r\n"), output)
        XCTAssertEqual(closed, 0)
    }
}
