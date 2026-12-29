import XCTest
@_spi(Inspection) @testable import TerminalSurface

/// 滚动位置、窗口尺寸、字号
final class ViewportTests: XCTestCase {
    private var stage: Stage!

    override func setUp() {
        stage = Stage()
        stage.write((1...100).map { "\($0)\r\n" }.joined())
        _ = stage.takeSent()
    }

    override func tearDown() { stage = nil }

    /// 按它给的大小开窗口，网格正好是那么多列、那么多行；小一点就放不下了
    func testSizeForAGrid() {
        for scale in [1.0, 2] {
            for (font, fontSize, lineHeight) in [("\"Dudu Calligraphy\"", "22px", "1.3"), ("Menlo", "13px", "1.2"), ("Georgia", "17.5px", "1.55")] {
                stage = Stage(scale: scale)
                stage.apply { ($0.fontFamily, $0.fontSize, $0.lineHeight) = (font, fontSize, lineHeight) }
                let size = stage.surface.size(columns: 80, rows: 24), name = "\(font) \(scale)x"
                stage.resize(width: size.width, height: size.height, scale: scale)
                XCTAssertEqual([stage.gridSize.cols, stage.gridSize.rows], [80, 24], name)
                stage.resize(width: size.width - 1, height: size.height - 1, scale: scale)
                XCTAssertEqual([stage.gridSize.cols, stage.gridSize.rows], [79, 23], name)
            }
        }
    }

    // MARK: 贴着底

    func testShrinkingWindowStaysAtBottom() {
        stage.resize(height: 300)
        XCTAssertEqual(stage.gapToBottom, 0, accuracy: 1)
        stage.write("more\r\n")
        XCTAssertEqual(stage.gapToBottom, 0, accuracy: 1)
        for height in stride(from: 568.0, through: 390, by: -12) { stage.resize(height: height) }
        XCTAssertEqual(stage.gapToBottom, 0, accuracy: 1)
        XCTAssertFalse(stage.hasStalePixels)
    }

    func testShrinkingWindowKeepsPlaceInHistory() {
        stage.inspector.scroll(to: 0)
        stage.settle()
        stage.resize(height: 468)
        XCTAssertEqual(stage.inspector.scrollTop, 0)
        XCTAssertGreaterThan(stage.gapToBottom, 100)
    }

    func testOutputDoesNotMoveHistory() {
        stage.inspector.scroll(to: 300)
        stage.settle()
        let lines = stage.visibleLines
        stage.write("more\r\nmore\r\n")
        XCTAssertEqual(stage.visibleLines, lines)
    }

    func testTypingReturnsToBottom() {
        for action in [{ $0.press(.named(.enter)) }, { $0.type("x") }, { $0.surface.pasteToTerminal(Array("p".utf16)) }] as [(Stage) -> Void] {
            stage.inspector.scroll(to: 0)
            stage.settle()
            action(stage)
            stage.settle()
            XCTAssertEqual(stage.gapToBottom, 0, accuracy: 1)
        }
    }

    /// 自动应答不是用户敲的，不该动视口
    func testRepliesDoNotScroll() {
        stage.inspector.scroll(to: 0)
        stage.settle()
        stage.write("\u{1B}[6n")
        XCTAssertEqual(stage.inspector.scrollTop, 0)
    }

    // MARK: 滚轮

    /// 往上划的惯性还没完就敲了键：回到底部，剩下的惯性不能再把视口推上去；停一下再划照常
    func testMomentumIsSwallowedAfterTyping() {
        for step in 0..<6 { stage.wheel(-60, isMomentum: step > 0) }
        XCTAssertGreaterThan(stage.gapToBottom, 100)
        stage.press(.named(.enter))
        for _ in 0..<8 { stage.wheel(-12, isMomentum: true) }
        stage.settle()
        XCTAssertEqual(stage.gapToBottom, 0, accuracy: 1)
        stage.wait(0.5)
        for step in 0..<4 { stage.wheel(-60, isMomentum: step > 0) }
        XCTAssertGreaterThan(stage.gapToBottom, 100)
    }

    /// 画面滚起来之后指针移到边距上，惯性还在画面上
    func testMomentumStaysWithTheTerminal() {
        let margin = CGPoint(x: 5, y: 5)
        stage.wheel(-60)
        stage.wheel(-60, at: margin, isMomentum: true)
        XCTAssertEqual(stage.gapToBottom, 120, accuracy: 1)
        stage.wheel(-60, at: margin)
        XCTAssertEqual(stage.gapToBottom, 120, accuracy: 1, "新的一次划动从边距上开始，不滚画面")
    }

    // MARK: 尺寸

    func testGridFollowsTheWindow() {
        XCTAssertEqual(stage.gridSize.cols, 69)
        XCTAssertEqual(stage.gridSize.rows, 16)
        stage.resize(width: 1200, height: 848)
        XCTAssertEqual(stage.gridSize.cols, 105)
        XCTAssertEqual(stage.gridSize.rows, 24)
    }

    func testExtremeSizes() {
        for (width, height) in [(1.0, 1.0), (60, 40), (5000, 200), (300, 2000), (800, 568)] {
            stage.resize(width: width, height: height)
            stage.write("size \(width)\r\n")
            XCTAssertGreaterThanOrEqual(stage.gridSize.cols, 2)
            XCTAssertGreaterThanOrEqual(stage.gridSize.rows, 1)
            XCTAssertFalse(stage.hasStalePixels)
        }
    }

    /// 行距总是偶数个设备像素：▀▄ 这类字要把格子对半切
    func testRowPitchIsAnEvenNumberOfPixels() {
        for scale in [1, 1.25, 1.5, 2, 3] {
            stage.resize(scale: scale)
            let pixels = stage.inspector.metrics.rowHeight * scale
            XCTAssertEqual(pixels, (pixels / 2).rounded() * 2, accuracy: 1e-6, "缩放比 \(scale)")
        }
    }

    // MARK: 换到缩放比不同的屏

    /// 23px 字在一倍屏和两倍屏上行距一样，不会触发重新量测，光标也得跟着换算
    func testCursorSurvivesAScaleChange() throws {
        stage.write("prompt")
        stage.perform(.fontBigger)
        let pitch = stage.inspector.metrics.rowHeight, before = try XCTUnwrap(stage.inspector.cursorRow?.box.cursorRect)
        stage.resize(scale: 1)
        XCTAssertEqual(stage.inspector.metrics.rowHeight, pitch)
        let after = try XCTUnwrap(stage.inspector.cursorRow?.box.cursorRect)
        XCTAssertEqual(after.minX, before.minX, accuracy: 1)
        XCTAssertEqual(after.width, before.width, accuracy: 1)
        XCTAssertEqual(after.height, before.height, accuracy: 1)
    }

    func testHistoryPositionSurvivesAScaleChange() {
        stage.perform(.fontBigger)
        stage.inspector.scroll(to: 700)
        stage.settle()
        for scale in [1.0, 2] {
            stage.resize(scale: scale)
            XCTAssertEqual(stage.inspector.scrollTop, 700, accuracy: 1)
        }
    }

    // MARK: 字号和清屏

    func testZoom() {
        let metrics = stage.inspector.metrics, grid = stage.gridSize
        stage.perform(.fontBigger)
        stage.perform(.fontBigger)
        XCTAssertEqual(stage.inspector.metrics.fontSize, metrics.fontSize + 2)
        XCTAssertLessThan(stage.gridSize.cols, grid.cols)
        for _ in 0..<40 { stage.perform(.fontSmaller) }
        XCTAssertEqual(stage.inspector.metrics.fontSize, 6)
        stage.perform(.fontReset)
        XCTAssertEqual(stage.inspector.metrics, metrics)
        XCTAssertEqual(stage.gridSize.cols, grid.cols)
    }

    func testClearKeepsThePrompt() {
        stage.write("$ prompt")
        stage.perform(.clear)
        XCTAssertEqual(stage.allLines.filter { !$0.isEmpty }, ["$ prompt"])
        XCTAssertEqual(stage.visibleLines.first, "$ prompt")
        XCTAssertEqual(stage.surface.terminal.buffer.active.baseY, 0)
    }

    func testClearLeavesFullScreenProgramsAlone() {
        stage.write("\u{1B}[?1049h\u{1B}[HALT CONTENT")
        stage.perform(.clear)
        XCTAssertEqual(stage.visibleLines.first, "ALT CONTENT")
    }
}
