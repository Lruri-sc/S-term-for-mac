import XCTest
@testable import AppShell

final class LaunchOptionsTests: XCTestCase {
    func testNoActivateIsOptIn() {
        XCTAssertFalse(LaunchOptions(arguments: ["/S-term"]).noActivate)
        XCTAssertTrue(LaunchOptions(arguments: ["/S-term", "--no-activate"]).noActivate)
    }
}
