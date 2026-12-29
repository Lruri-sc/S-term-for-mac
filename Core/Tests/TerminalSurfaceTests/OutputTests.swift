import TerminalHost
import XCTest
@_spi(Inspection) @testable import TerminalSurface

/// 程序的输出怎么变成画面上的行
final class OutputTests: XCTestCase {
    /// 回滚区满了之后旧行不断被挤掉，行和缓冲区不能错位，有重复的行（空行）也一样
    func testRowsMatchTheBufferWhenScrollbackIsFull() {
        let stage = Stage()
        stage.write((0..<800).map { "u\($0)\r\n\r\n" }.joined())
        XCTAssertEqual(stage.allLines, bufferLines(of: stage))
        for batch in 0..<6 {
            stage.write("x\(batch)\r\n\r\ny\(batch)\r\n")
            XCTAssertEqual(stage.allLines, bufferLines(of: stage))
        }
    }

    /// 一帧里来了成千上万行，只先排看得见的，剩下的空下来再补
    func testHugeOutputIsCompletedLater() {
        let stage = Stage()
        stage.write((0..<5000).map { "line \($0)\r\n" }.joined())
        XCTAssertEqual(stage.allLines, bufferLines(of: stage))
        XCTAssertFalse(stage.hasStalePixels)
    }

    /// 每帧只有几毫秒用来补欠着的行，已经补完的再多也不能占这点时间，不然永远补不完，一直空转
    func testPostponedRowsAreFinishedInTheEnd() {
        let stage = Stage()
        stage.clockStep = 0.001
        stage.surface.feed((0..<1000).map { "line \($0)\r\n" }.joined())
        for _ in 0..<500 where !stage.inspector.isSettled { stage.frame() }
        XCTAssertTrue(stage.inspector.isSettled)
        XCTAssertEqual(stage.allLines, bufferLines(of: stage))
    }

    /// 欠着一部分的时候回滚区又从头上丢掉几行
    func testRowsAreDroppedWhileOthersArePostponed() {
        let stage = Stage()
        stage.clockStep = 0.001
        for batch in 0..<6 {
            stage.surface.feed((0..<900).map { "\(batch) \($0)\r\n" }.joined())
            for _ in 0..<20 { stage.frame() }
        }
        stage.clockStep = 0
        stage.settle()
        XCTAssertEqual(stage.allLines, bufferLines(of: stage))
        XCTAssertFalse(stage.hasStalePixels)
    }

    func testEmptyScreenAfterReset() {
        let stage = Stage()
        stage.write("\u{1B}[41mred\u{1B}[6 q\r\nmore\u{1B}c")
        XCTAssertEqual(stage.visibleLines.filter { !$0.isEmpty }, [])
        XCTAssertEqual(stage.cursorX, 0)
    }

    // MARK: 同步输出（DEC 2026）

    func testFrameIsHeldUntilSynchronizedOutputEnds() {
        let stage = Stage()
        stage.write("BASE")
        stage.write("\u{1B}[?2026h\u{1B}[2J\u{1B}[HHELD")
        XCTAssertEqual(stage.visibleLines.first, "BASE")
        stage.write("\u{1B}[?2026l")
        XCTAssertEqual(stage.visibleLines.first, "HELD")
    }

    func testSynchronizedOutputTimesOut() {
        let stage = Stage()
        stage.write("\u{1B}[?2026h\u{1B}[HNEVER CLOSED")
        XCTAssertNotEqual(stage.visibleLines.first, "NEVER CLOSED")
        stage.wait(1.1)
        XCTAssertEqual(stage.visibleLines.first, "NEVER CLOSED")
    }

    // MARK: 光标

    func testCursorFollowsNaturalTextWidth() throws {
        let stage = Stage()
        stage.write("ab中文")
        let row = try XCTUnwrap(stage.inspector.cursorRow), text = try XCTUnwrap(row.box.boundingRect(0..<4))
        XCTAssertFalse(row.box.content.isAnchored)
        XCTAssertEqual(try XCTUnwrap(stage.cursorX), text.maxX, accuracy: 0.5)
    }

    func testCursorSitsOnTheGridInBoxDrawing() throws {
        let stage = Stage()
        stage.write("│ abc │\u{1B}[1;7H")
        XCTAssertEqual(try XCTUnwrap(stage.cursorX), 6 * stage.inspector.metrics.columnWidth, accuracy: 0.05)
    }

    /// 光标盖住的字要用背景色重画一遍。字比光标窄时一次盖住好几个
    func testBlockCursorRedrawsTheTextUnderIt() throws {
        let stage = Stage()
        func text() throws -> String { String(decoding: try XCTUnwrap(stage.inspector.cursorRow).box.cursorText, as: UTF16.self) }
        stage.write("hello\u{1B}[3D")
        XCTAssertEqual(try text(), "llo")
        stage.write("\u{1B}[6 q")
        XCTAssertEqual(try text(), "", "竖线光标不盖着字")
        stage.write("\u{1B}[0 q\u{1B}[2K\r\u{1B}[8mhid\u{1B}[0m\u{1B}[2D")
        XCTAssertEqual(try text(), "", "隐藏的文字不能露出来")
        stage.write("\u{1B}[2K\r中文\u{1B}[1;2H")
        XCTAssertEqual(try text(), "中", "停在宽字的后半格，也从这个字开始画")
        XCTAssertEqual(stage.cursorX, 0)
    }

    func testHiddenCursor() {
        let stage = Stage()
        stage.write("\u{1B}[?25l")
        XCTAssertNil(stage.cursorX)
        stage.write("\u{1B}[?25h")
        XCTAssertNotNil(stage.cursorX)
    }

    /// 翻着历史时来了一大批输出：远处的行先欠着，光标那一行不能欠，不然滚回来看不见光标
    func testCursorSurvivesHugeOutputWhileReadingHistory() {
        let stage = Stage()
        stage.write((0..<200).map { "old \($0)\r\n" }.joined())
        stage.inspector.scroll(to: 100)
        stage.settle()
        stage.write((0..<2000).map { "\($0)\r\n" }.joined() + ">>> ")
        stage.inspector.scrollToBottom()
        stage.settle()
        XCTAssertGreaterThan(stage.cursorX ?? 0, 0)
    }

    /// 缩放之后光标的框对不齐整像素：往哪边取整都不能把旧的留在画面上
    func testMovingTheCursorLeavesNothingBehind() {
        for zoom in [0, 3, 7, 18] {
            let stage = Stage(Settings())
            stage.write("one two three\r\n$ some command")
            for _ in 0..<zoom { stage.perform(.fontBigger) }
            for _ in 0..<4 { stage.write("\u{1B}[D") }
            XCTAssertFalse(stage.hasStalePixels, "放大 \(zoom) 级")
        }
    }

    /// 比一个像素还细的竖条，平滑的边会多出一排
    func testThinBarsLeaveNothingBehind() {
        var settings = Settings()
        (settings.fontFamily, settings.fontSize, settings.lineHeight) = ("Menlo", "11px", "2")
        let stage = Stage(settings, width: 300, height: 200, scale: 1)
        for text in ["a\r\nb\r\nc\r\n", "\u{1B}[2;1H|▏▕\u{1FB70}\u{1FB7F}⣿|", "\u{1B}[2;1H\u{1B}[2K", "\u{1B}[1;1Hxx\u{1B}[3;1Hyy"] {
            stage.write(text)
            XCTAssertFalse(stage.hasStalePixels, text.debugDescription)
        }
    }

    // MARK: 全屏程序

    /// 备用屏里比窗口宽的行：超得不多收字距，超得多缩字号，总之不能被裁掉
    func testWideRowsAreFittedInAlternateScreen() throws {
        let stage = Stage()
        let cols = stage.surface.terminal.cols
        stage.write("\u{1B}[?1049h" + String(repeating: "W", count: cols) + "\r\nshort")
        let rows = stage.inspector.rows(margin: 0)
        let text = try XCTUnwrap(rows[0].box.boundingRect(0..<cols))
        XCTAssertLessThanOrEqual(text.maxX, rows[0].frame.width + 0.5)
        XCTAssertEqual(rows[0].frame.height, rows[1].frame.height)
    }

    /// 收过字距的行，放大之后也要跟着变大。行距写死、窗口又窄时网格不变，程序不会重画它
    func testFittedRowsFollowTheZoom() throws {
        var settings = Settings(), checked = 0
        (settings.fontFamily, settings.lineHeight) = ("Helvetica", "26px")
        for width in stride(from: 240.0, through: 400, by: 7) {
            let stage = Stage(settings, width: width, height: 300), grid = stage.gridSize
            stage.write("\u{1B}[?1049h\u{1B}[H" + String("WMW你好MWM文字 WWWMMM".prefix(grid.cols * 2 / 3)))
            func height() throws -> CGFloat { try XCTUnwrap(stage.inspector.rows(margin: 0).first?.box.boundingRect(0..<1)).height }
            let before = try height()
            stage.perform(.fontSmaller)
            guard stage.gridSize == grid else { continue }
            checked += 1
            XCTAssertLessThan(try height(), before, "宽 \(width)")
        }
        XCTAssertGreaterThan(checked, 0)
    }

    /// 普通屏上同样的行照常折行
    func testWideRowsWrapInNormalScreen() {
        let stage = Stage()
        stage.write(String(repeating: "W", count: stage.surface.terminal.cols) + "\r\nshort")
        let rows = stage.inspector.rows(margin: 0)
        XCTAssertGreaterThan(rows[0].frame.height, rows[1].frame.height * 1.5)
    }

    func testPaddingTakesTheColorOfAFullScreenProgram() {
        let stage = Stage()
        stage.write("\u{1B}[?1049h\u{1B}[44m\u{1B}[2J")
        XCTAssertTrue(stage.inspector.isPaddingExtended)
        stage.write("\u{1B}[0m\u{1B}[?1049l")
        XCTAssertFalse(stage.inspector.isPaddingExtended)
    }

    // MARK: 标题和响铃

    func testTitle() {
        let stage = Stage()
        stage.write("\u{1B}]0;my title\u{07}")
        XCTAssertEqual(stage.titles, ["my title"])
        stage.write("\u{1B}]2;\u{07}")
        XCTAssertEqual(stage.titles, ["my title", ""])
    }

    func testBell() {
        let stage = Stage()
        stage.write("a\u{07}b\u{07}")
        XCTAssertEqual(stage.bellCount, 2)
    }

    // MARK: 问答

    func testQueriesAreAnswered() {
        let stage = Stage()
        let replies = [
            "\u{1B}[6n": "\u{1B}[1;1R",
            "\u{1B}[c": "\u{1B}[?1;2c",
            "\u{1B}]10;?\u{07}": "\u{1B}]10;rgb:0000/0000/0000\u{1B}\\",
            "\u{1B}]11;?\u{07}": "\u{1B}]11;rgb:ffff/ffff/ffff\u{1B}\\",
            "\u{1B}]4;1;?\u{07}": "\u{1B}]4;1;rgb:ffff/0000/0000\u{1B}\\",
            "\u{1B}[>0q": "\u{1B}P>|S-term(1.0)\u{1B}\\",
            "\u{1B}]7501;?\u{07}": "\u{1B}]7501;?\u{1B}\\"
        ]
        for (query, reply) in replies {
            stage.write(query)
            XCTAssertEqual(stage.takeSent(), reply)
        }
    }

    /// 程序报告进展：做完了、出错了、等着回话，各提醒一次；用户回来敲过键之后，再有事才再提醒
    func testProgramsCallForTheUser() {
        let stage = Stage()
        func assertReminds(_ expected: Bool, _ report: String, _ note: String = "", line: UInt = #line) {
            let before = stage.attentionCount
            stage.write("\u{1B}]7501;\(report)\u{1B}\\")
            XCTAssertEqual(stage.attentionCount - before, expected ? 1 : 0, "\(report) \(note)", line: line)
        }
        assertReminds(false, "state=working:app=x:progress=40")
        assertReminds(true, "state=done:app=x")
        assertReminds(false, "app=x:state=done:msg=b2s=", "已经提醒过")
        assertReminds(false, "state=working")
        assertReminds(true, "state=blocked:kind=question")

        stage.type("y")
        assertReminds(true, "state=blocked:kind=permission", "答完一个又来一个")
        assertReminds(true, "state=error:id=a/b", "另一件事")
        assertReminds(false, "state=clear:id=a")
        assertReminds(true, "state=error:id=a/b")
        assertReminds(false, "state=blocked", "上面清掉的不包括它")
        stage.write("\u{1B}c")
        assertReminds(true, "state=blocked", "终端重置过")
        assertReminds(false, "state=clear")
        assertReminds(true, " state=idle : state=done ", "写了两遍的算后一遍")

        for report in ["", "done", "state=finished", "state=idle", "state", "=done:=:", "state=done:msg=" + String(repeating: "a", count: 4096)] {
            stage.type("y")
            assertReminds(false, report)
        }
        XCTAssertEqual(stage.takeSent().filter { $0 != "y" }, "", "报告不用回答")
    }

    func testFocusIsReported() {
        let stage = Stage()
        stage.write("\u{1B}[?1004h")
        stage.surface.setFocused(false)
        stage.surface.setFocused(true)
        XCTAssertEqual(stage.takeSent(), "\u{1B}[O\u{1B}[I")
    }

    // MARK: 工具

    private func bufferLines(of stage: Stage) -> [String] {
        let buffer = stage.surface.terminal.buffer.active
        return (0..<buffer.length).map { index in
            String(decoding: buffer.getLine(index)?.translateToString(trimRight: true) ?? [], as: UTF16.self)
        }
    }
}
