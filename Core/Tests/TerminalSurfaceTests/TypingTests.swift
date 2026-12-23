import InputLogic
import TerminalHost
import XCTest
@_spi(Inspection) @testable import TerminalSurface

/// 键盘、输入法、复制粘贴
final class TypingTests: XCTestCase {
    private var stage: Stage!

    override func setUp() { stage = Stage() }
    override func tearDown() { stage = nil }

    // MARK: 选中之后接着打字

    func testTypingAfterDraggingASelection() throws {
        stage.write("selectable text here\r\n")
        stage.drag(from: try XCTUnwrap(stage.point(of: "selectable")), to: try XCTUnwrap(stage.point(of: "here")))
        XCTAssertFalse(stage.inspector.selectedText.isEmpty)
        stage.type("qw")
        XCTAssertEqual(stage.takeSent(), "qw")
        XCTAssertTrue(stage.inspector.selectedText.isEmpty)
    }

    func testTypingAfterSelectAll() {
        stage.write("text")
        stage.perform(.selectAll)
        XCTAssertTrue(stage.surface.selectedText.hasPrefix("text\n"))
        stage.type("e")
        XCTAssertEqual(stage.takeSent(), "e")
        XCTAssertEqual(stage.surface.selectedText, "")
    }

    func testTypingAfterClickingTheMargin() {
        stage.click(at: CGPoint(x: 4, y: 4))
        stage.type("r")
        XCTAssertEqual(stage.takeSent(), "r")
    }

    /// 只按修饰键、按 Cmd+C 不清选区，留给复制
    func testModifiersKeepTheSelection() {
        stage.write("text")
        stage.inspector.select(from: (0, 0), to: (0, 4))
        stage.press(.named(.shift), .shift)
        stage.press(.character("c"), .command)
        XCTAssertEqual(stage.surface.selectedText, "text")
    }

    // MARK: 按键

    func testArrowKeysFollowTheProgramsMode() {
        stage.press(.named(.arrowUp))
        stage.write("\u{1B}[?1h")
        stage.press(.named(.arrowUp))
        stage.press(.named(.arrowLeft))
        XCTAssertEqual(stage.takeSent(), "\u{1B}[A\u{1B}OA\u{1B}OD")
    }

    func testSpecialKeys() {
        stage.press(.named(.tab), .shift)
        for key in [NamedKey.delete, .home, .end, .f5, .backspace, .enter] { stage.press(.named(key)) }
        XCTAssertEqual(stage.takeSent(), "\u{1B}[Z\u{1B}[3~\u{1B}[H\u{1B}[F\u{1B}[15~\u{7F}\r")
    }

    // MARK: 粘贴

    func testPastedNewlinesBecomeReturns() {
        stage.clipboard = "x\ny\r\nz"
        stage.perform(.paste)
        XCTAssertEqual(stage.takeSent(), "x\ry\rz")
    }

    /// 括号粘贴：内容里的 ESC 和控制字符去掉，不然可以自己写一个结束标记，后面的就当成敲的了
    func testBracketedPasteCannotBeEscaped() {
        stage.write("\u{1B}[?2004h")
        stage.clipboard = "ab\u{1B}[201~cd\u{03}ef\nsecond"
        stage.perform(.paste)
        XCTAssertEqual(stage.takeSent(), "\u{1B}[200~ab[201~cdef\rsecond\u{1B}[201~")
    }

    // MARK: 复制

    func testCopiedText() {
        let cols = stage.surface.terminal.cols, long = String(repeating: "x", count: cols + 20)
        stage.write("def f():\r\n    a = 1\r\n\r\n    return a\r\n\(long)\r\n│ box │\r\nlast")
        stage.inspector.select(from: (0, 0), to: (7, 4))
        stage.perform(.copy)
        XCTAssertEqual(stage.copied, ["def f():\n    a = 1\n\n    return a\n\(long)\n│ box │\nlast"], "空行是空的，折成两行的接回一行")
    }

    func testCopiedPartOfRows() {
        stage.write("def f():\r\n    a = 1\r\n\r\n    return a\r\n")
        stage.inspector.select(from: (1, 4), to: (3, 10))
        stage.perform(.copy)
        XCTAssertEqual(stage.copied, ["a = 1\n\n    return"])
    }

    func testCopyWithoutSelectionLeavesTheClipboardAlone() {
        stage.write("text")
        stage.perform(.copy)
        XCTAssertEqual(stage.copied, [])
    }

    // MARK: 输入法

    func testCompositionIsDrawnAtTheCursor() throws {
        stage.write("echo ")
        let cursor = try XCTUnwrap(stage.cursorX)
        stage.compose("nihao")
        let row = try XCTUnwrap(stage.inspector.cursorRow)
        XCTAssertNil(row.box.cursorRect, "组字时不画光标")
        XCTAssertEqual(try XCTUnwrap(row.box.preeditRect).minX, cursor, accuracy: 0.5)
        XCTAssertEqual(stage.visibleLines.first, "echo", "还没上屏的字不算在行里")
        XCTAssertEqual(stage.inspector.inputAnchor.x, row.frame.minX + cursor, accuracy: 2, "候选框贴着光标")
        XCTAssertEqual(stage.takeSent(), "")
        stage.commit("你好")
        XCTAssertEqual(stage.takeSent(), "你好")
        XCTAssertNil(stage.inspector.cursorRow?.box.preeditRect)
        XCTAssertNotNil(stage.inspector.cursorRow?.box.cursorRect)
    }

    /// 笔画会伸出文字的框：g 的尾巴在左边，汉字的头顶在上边。画的时候不能缺，取消之后不能留
    func testCompositionIsRepaintedToItsLastPixel() {
        for lineHeight in ["1.3", "1"] {
            for isAlternate in [false, true] {
                var settings = Settings()
                settings.lineHeight = lineHeight
                let stage = Stage(settings, width: 420, height: 260)
                stage.write((isAlternate ? "\u{1B}[?1049h" : "") + "first line\r\nab ")
                for text in ["g", "gong", "j", "jia you", "加油", "你好", "f", ""] {
                    stage.compose(text)
                    XCTAssertFalse(stage.hasStalePixels, "行距 \(lineHeight)，\(text.debugDescription)")
                }
                // 上屏的字回显和下一次组字赶在同一帧
                stage.compose("gfj")
                stage.surface.feed("加油")
                stage.compose("")
                XCTAssertFalse(stage.hasStalePixels, "行距 \(lineHeight)，回显")
            }
        }
    }

    func testCancelledCompositionSendsNothing() {
        stage.compose("nihao")
        stage.compose("")
        XCTAssertEqual(stage.takeSent(), "")
        XCTAssertNotNil(stage.inspector.cursorRow?.box.cursorRect)
    }

    /// 点鼠标、切走窗口：组到一半的字原样上屏
    func testInterruptedCompositionIsSentAsIs() {
        stage.compose("ni")
        stage.surface.finishComposition()
        XCTAssertEqual(stage.takeSent(), "ni")
        stage.surface.finishComposition()
        XCTAssertEqual(stage.takeSent(), "")
    }

    func testOpeningFindSendsTheComposition() {
        stage.compose("ni")
        stage.perform(.find)
        XCTAssertEqual(stage.takeSent(), "ni")
        XCTAssertEqual(String(decoding: stage.inspector.find.value, as: UTF16.self), "")
    }
}
