import XCTest
@testable import TerminalHost

final class SessionMessageTests: XCTestCase {
    /// 期望值是 JS 的 toDateString() + toTimeString()
    func testLastLogin() {
        compare(Fixtures.node.lastLogin) { row in
            let actual = SessionMessage.lastLogin(at: Date(timeIntervalSince1970: row.time), timeZone: TimeZone(identifier: row.timeZone)!, terminalNumber: 123)
            return actual == "Last login: \(row.text) on ttys123\r\n" ? nil : "\(row.timeZone) \(row.time) → \(actual.debugDescription)，应为 \(row.text)"
        }
    }

    func testTerminalNumberIsThreeDigits() {
        for _ in 0..<200 {
            XCTAssertNotNil(SessionMessage.lastLogin().range(of: "on ttys[1-9][0-9][0-9]\r\n$", options: .regularExpression))
        }
    }

    func testExitMessage() {
        XCTAssertEqual(SessionMessage.exited(code: 7), "\r\n[Process exited with code 7. Press Cmd/Ctrl+N for a new window.]\r\n")
    }
}
