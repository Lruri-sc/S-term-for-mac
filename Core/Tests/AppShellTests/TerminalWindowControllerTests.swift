import AppKit
import XCTest
@testable import AppShell

/// 只建窗口、不显示，免得跑测试时屏幕上闪窗口。
@MainActor
final class TerminalWindowControllerTests: XCTestCase {
    private var events: [String] = []
    private let defaults = MemoryDefaults()
    private lazy var app = AppController(options: LaunchOptions(arguments: []), defaults: defaults, makeContent: { _, _ in fatalError("这里不经过 AppController 开窗口") })

    func testContentStartsInAWindowOfItsFinalSize() {
        let controller = makeController()
        XCTAssertEqual(events, ["start (801.0, 243.0)"])
        XCTAssertEqual(controller.window.contentLayoutRect.size, NSSize(width: 801, height: 243))
        XCTAssertEqual(controller.window.frame.origin, NSPoint(x: 100, y: 100))
        XCTAssertTrue(controller.window.firstResponder === controller.window.contentView)
        XCTAssertEqual(controller.window.title, "S-term")
        XCTAssertEqual(controller.window.tabbingMode, .disallowed)
        XCTAssertFalse(controller.window.isVisible)
        controller.window.close()
    }

    /// 改过大小之后，新开的窗口和下次启动都照着来；全屏不算
    func testNewWindowsKeepTheLastSize() {
        let first = makeController()
        XCTAssertNil(app.windowSize)
        let size = NSSize(width: 700, height: 500), frame = first.window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        first.window.setFrame(frame, display: false)
        XCTAssertEqual(app.windowSize, size)

        let nothing = Notification(name: NSWindow.didResizeNotification)
        first.windowWillEnterFullScreen(nothing)
        first.window.setFrame(NSRect(x: 0, y: 0, width: 2000, height: 1000), display: false)
        first.windowDidEnterFullScreen(nothing)
        first.windowWillExitFullScreen(nothing)
        first.window.setFrame(frame, display: false)
        first.windowDidExitFullScreen(nothing)
        XCTAssertEqual(app.windowSize, size)

        let second = makeController(), relaunched = AppController(options: LaunchOptions(arguments: []), defaults: defaults, makeContent: { _, _ in fatalError() })
        XCTAssertEqual(second.window.contentLayoutRect.size, size)
        XCTAssertEqual(relaunched.windowSize, size)
        for broken in ["", "很大", "{0, 500}", "{-3, 500}", "{nan, 500}"] {
            defaults.values = ["windowSize": broken]
            XCTAssertNil(app.windowSize, broken)
        }
        [first, second].forEach { $0.window.close() }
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
        TerminalWindowController(app: app, size: app.windowSize, place: { NSRect(origin: NSPoint(x: 100, y: 100), size: $0) }) { _ in
            RecordingContent { [unowned self] in events.append($0) }
        }
    }
}

/// 不往磁盘上写
private final class MemoryDefaults: UserDefaults {
    var values: [String: String] = [:]
    override func string(forKey name: String) -> String? { values[name] }
    override func set(_ value: Any?, forKey name: String) { values[name] = value as? String }
}

@MainActor
private final class RecordingContent: TerminalContent {
    let view: NSView = FocusableView()
    private let record: (String) -> Void

    init(record: @escaping (String) -> Void) { self.record = record }
    deinit { MainActor.assumeIsolated { record("content freed") } }

    var runningPrograms: [String] { [] }
    var currentDirectory: String? { nil }

    func size(columns: Int, rows: Int) -> NSSize { NSSize(width: columns * 10 + 1, height: rows * 10 + 3) }
    func start() { record("start \(view.frame.size)") }
    func perform(_ command: AppCommand) { record(command.rawValue) }
    func close() { record("close") }
}

private final class FocusableView: NSView {
    override var acceptsFirstResponder: Bool { true }
}
