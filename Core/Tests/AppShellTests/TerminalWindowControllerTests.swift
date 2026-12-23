import AppKit
import XCTest
@testable import AppShell

/// 只建窗口、不显示，免得跑测试时屏幕上闪窗口。
@MainActor
final class TerminalWindowControllerTests: XCTestCase {
    private let frame = NSRect(x: 100, y: 100, width: 800, height: 600)
    private var events: [String] = []
    private lazy var app = AppController(options: LaunchOptions(arguments: []), makeContent: { _, _ in fatalError("这里不经过 AppController 开窗口") })

    func testContentStartsInAWindowOfItsFinalSize() {
        let controller = makeController()
        XCTAssertEqual(events, ["start \(controller.window.contentLayoutRect.size)"])
        XCTAssertEqual(controller.window.frame, frame)
        XCTAssertTrue(controller.window.firstResponder === controller.window.contentView)
        XCTAssertEqual(controller.window.title, "S-term")
        XCTAssertEqual(controller.window.tabbingMode, .disallowed)
        XCTAssertFalse(controller.window.isVisible)
        controller.window.close()
    }

    func testTitleFollowsTheContent() {
        let controller = makeController()
        controller.setTitle("project — vim")
        XCTAssertEqual(controller.window.title, "project — vim")
        controller.window.close()
    }

    func testClosingEndsTheContentOnceAndFreesEverything() {
        weak var controller: TerminalWindowController?
        weak var window: NSWindow?
        autoreleasepool {
            let created = makeController()
            controller = created
            window = created.window
            events = []
            created.perform(.copy)
            created.closeWindow()
            created.closeContent()
            created.perform(.paste)
        }
        XCTAssertEqual(events, ["copy", "close", "content freed"])
        XCTAssertNil(controller)
        XCTAssertNil(window)
    }

    private func makeController() -> TerminalWindowController {
        TerminalWindowController(app: app, frame: frame) { _ in
            RecordingContent { [unowned self] in events.append($0) }
        }
    }
}

@MainActor
private final class RecordingContent: TerminalContent {
    let view: NSView = FocusableView()
    private let record: (String) -> Void

    init(record: @escaping (String) -> Void) { self.record = record }
    deinit { MainActor.assumeIsolated { record("content freed") } }

    var runningPrograms: [String] { [] }
    var currentDirectory: String? { nil }

    func start() { record("start \(view.frame.size)") }
    func perform(_ command: AppCommand) { record(command.rawValue) }
    func close() { record("close") }
}

private final class FocusableView: NSView {
    override var acceptsFirstResponder: Bool { true }
}
