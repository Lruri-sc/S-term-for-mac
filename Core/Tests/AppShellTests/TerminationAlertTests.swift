import AppKit
import XCTest
@testable import AppShell

/// 只看写了什么，不弹出来
@MainActor
final class TerminationAlertTests: XCTestCase {
    func testClosingWindow() {
        let alert = TerminationAlert.closingWindow(["llama-server"])
        XCTAssertEqual(alert.messageText, "Do you want to terminate running processes in this window?")
        XCTAssertEqual(alert.informativeText, "Closing this window will terminate the running process llama-server.")
        XCTAssertEqual(alert.buttons.map(\.title), ["Terminate", "Cancel"])
    }

    func testQuitting() {
        let alert = TerminationAlert.quitting(["llama-server", "vim"])
        XCTAssertEqual(alert.messageText, "Do you want to terminate running processes and quit?")
        XCTAssertEqual(alert.informativeText, "Quitting will terminate the running processes: llama-server, vim.")
    }
}
