import CoreGraphics
import TerminalHost
import XCTest
@_spi(Inspection) @testable import TerminalSurface

/// 右上角的提示
final class NoticeTests: XCTestCase {
    private var stage: Stage!
    private let lines = ["Check ~/chloe-term/config.txt", "line 3: missing \",\""]

    override func setUp() {
        stage = Stage()
        stage.write((1...40).map { "line \($0) " + String(repeating: "word ", count: 12) + "\r\n" }.joined())
        _ = stage.takeSent()
    }

    override func tearDown() { stage = nil }

    private func show(_ lines: [String]) {
        stage.surface.notice = lines
        stage.settle()
    }

    private func pixels() -> Data { Data(bytes: stage.canvas.memory, count: stage.canvas.bytesPerRow * stage.canvas.height) }

    /// 提示框的位置，CSS px
    private var frame: CGRect? {
        stage.surface.noticeBox.map { box in
            let scale = stage.surface.container.viewport.scale
            return CGRect(x: Double(box.frame.x) / scale, y: Double(box.frame.y) / scale, width: Double(box.frame.width) / scale, height: Double(box.frame.height) / scale)
        }
    }

    func testAppearsAndDisappears() throws {
        let plain = pixels()
        XCTAssertNil(frame)
        show(lines)
        let box = try XCTUnwrap(frame)
        XCTAssertEqual(box.maxX, 788, accuracy: 0.5, "离右边 12")
        XCTAssertEqual(box.minY, 8, accuracy: 0.5)
        XCTAssertGreaterThan(box.minX, 200)
        XCTAssertNotEqual(pixels(), plain)
        XCTAssertFalse(stage.hasStalePixels)
        show(lines + ["one more"])
        XCTAssertGreaterThan(try XCTUnwrap(frame).height, box.height)
        XCTAssertFalse(stage.hasStalePixels)
        show([])
        XCTAssertEqual(pixels(), plain, "收起来之后画面和原来一样")
    }

    /// 查找条开着时排在它下面；字号、窗口、颜色变了都跟着变
    func testFollowsEverythingElse() throws {
        show(lines)
        let before = try XCTUnwrap(frame)
        stage.perform(.find)
        let below = try XCTUnwrap(frame)
        XCTAssertGreaterThan(below.minY, stage.surface.find.layout.bar.maxY / 2)
        XCTAssertFalse(stage.hasStalePixels)
        stage.press(.named(.escape))
        XCTAssertEqual(frame, before)
        stage.perform(.fontBigger)
        XCTAssertGreaterThan(try XCTUnwrap(frame).height, before.height)
        stage.perform(.fontReset)
        XCTAssertEqual(frame, before)
        stage.resize(width: 900)
        XCTAssertEqual(try XCTUnwrap(frame).maxX, 888, accuracy: 0.5)
        stage.apply { ($0.textColor, $0.backgroundColor) = ("#eeeeee", "#20304080") }
        XCTAssertFalse(stage.hasStalePixels)
        stage.resize(scale: 1)
        XCTAssertEqual(try XCTUnwrap(frame).maxX, 788, accuracy: 0.5)
        XCTAssertFalse(stage.hasStalePixels)
    }

    /// 窗口再窄、字再长也不出界
    func testLongLines() throws {
        for width in [1.0, 40, 200, 500, 800] {
            stage.resize(width: width, height: 300)
            show(["Check ~/chloe-term/config.txt", "unknown setting \"" + String(repeating: "长长的名字 👩‍👩‍👧", count: 30) + "\"", "a\nb\tc"])
            let box = try XCTUnwrap(frame)
            XCTAssertLessThanOrEqual(box.maxX, max(0, width - 12) + 0.5, "\(width)")
            if width >= 200 { XCTAssertGreaterThanOrEqual(box.minX, 11, "\(width)") }
            XCTAssertFalse(stage.hasStalePixels)
        }
        // 每一种宽度都排一遍：刚好放得下、刚好差一点的都会碰到
        let viewport = stage.surface.container.viewport
        for width in 1...1200 {
            let content = NoticeBox.Content(lines: ["Check ~/chloe-term/config.txt", "长长的名字 👩‍👩‍👧 long name 长长的名字 👩‍👩‍👧 long name"], top: 0, viewport: Viewport(width: Double(width) / 2, height: 300, scale: viewport.scale), generation: 0)
            let box = NoticeBox(content, typesetter: stage.surface.typesetter)
            if width >= 180 { XCTAssertGreaterThanOrEqual(Double(box.frame.x) / viewport.scale, 11.5, "\(width)") }
        }
    }

    // MARK: 鼠标

    func testClickingDismisses() throws {
        show(lines)
        let box = try XCTUnwrap(frame), middle = CGPoint(x: box.midX, y: box.midY), outside = CGPoint(x: 100, y: 300)
        stage.move(to: middle)
        XCTAssertEqual(stage.pointer, .arrow)
        stage.press(at: middle)
        stage.move(to: outside, held: .left)
        stage.release(at: outside)
        XCTAssertNotNil(frame, "按下之后挪到外面松开，不算点")
        XCTAssertEqual(stage.inspector.selectedText, [])
        stage.press(at: outside)
        stage.move(to: middle, held: .left)
        stage.release(at: middle)
        XCTAssertNotNil(frame, "从外面拖进来松开，也不算")
        XCTAssertNotEqual(stage.inspector.selectedText, [])
        stage.click(at: middle, clicks: 1)
        XCTAssertNil(frame)
        XCTAssertEqual(stage.dismissedNotices, 1)
        XCTAssertEqual(stage.pointer, .text, "指针底下现在是终端了")
        XCTAssertFalse(stage.hasStalePixels)
    }

    /// 点在提示上的，底下的程序和链接都收不到
    func testNothingReachesTheTerminal() throws {
        show(lines)
        let box = try XCTUnwrap(frame), middle = CGPoint(x: box.midX, y: box.midY)
        stage.write("\u{1B}[?1003h\u{1B}[?1006h\u{1B}[H" + String(repeating: "https://a.example/ ", count: 12))
        _ = stage.takeSent()
        stage.press(at: middle, .right)
        stage.release(at: middle, .right)
        XCTAssertFalse(stage.surface.contextMenu(x: middle.x, y: middle.y, modifiers: []))
        XCTAssertNil(stage.surface.word(atX: middle.x, y: middle.y))
        stage.wheel(-60, at: middle)
        XCTAssertNotNil(frame, "右键和滚轮不算点")
        stage.click(at: middle, clicks: 1, .command)
        XCTAssertNil(frame)
        XCTAssertEqual(stage.takeSent(), "")
        XCTAssertEqual(stage.opened, [])
        stage.click(at: middle)
        XCTAssertNotEqual(stage.takeSent(), "", "收起来之后就归程序了")
    }
}
