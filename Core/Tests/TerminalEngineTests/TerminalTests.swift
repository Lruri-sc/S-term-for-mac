import XCTest
import TerminalEngine

/// 原版里没有对应物的部分：Swift 接口自己的约定
final class TerminalTests: XCTestCase {
    func testDefaults() {
        let term = Terminal()
        XCTAssertEqual([term.cols, term.rows, term.scrollback], [80, 30, 1200])
        XCTAssertEqual(term.buffer.active.length, 30)
        XCTAssertEqual(term.buffer.alternate.length, 0)
        XCTAssertNil(term.linkURI(id: 1))
    }

    func testBufferViews() {
        let term = Terminal(cols: 4, rows: 2, scrollback: 0)
        XCTAssertFalse(term.buffer.normal.isAlternate)
        XCTAssertTrue(term.buffer.alternate.isAlternate)
        XCTAssertFalse(term.buffer.active.isAlternate)
        term.write("ab\u{1B}[?1049hc")
        XCTAssertTrue(term.buffer.active.isAlternate)
        XCTAssertEqual(term.buffer.normal.getLine(0)?.string(1), "b")
        XCTAssertEqual(term.buffer.alternate.getLine(0)?.string(2), "c")
    }

    func testLineIndexOutOfRange() {
        let buffer = Terminal(cols: 4, rows: 2, scrollback: 0).buffer.active
        XCTAssertNotNil(buffer.getLine(1))
        XCTAssertNil(buffer.getLine(2))
        XCTAssertNil(buffer.getLine(-1))
    }

    /// 取得的视图跟着缓冲区走；复位换掉缓冲区之后，旧视图停在旧的那个上
    func testViewFollowsItsBuffer() {
        let term = Terminal(cols: 4, rows: 2, scrollback: 0)
        let before = term.buffer.normal
        term.write("ab")
        XCTAssertEqual(before.cursorX, 2)
        term.reset()
        XCTAssertEqual(before.cursorX, 2)
        XCTAssertEqual(term.buffer.normal.cursorX, 0)
    }

    /// 程序跑着的时候换历史上限：只从头上裁，滚动区、写满一行还没折行的光标都不动
    func testChangingScrollback() {
        for isAlternate in [false, true] {
            let term = Terminal(cols: 4, rows: 4, scrollback: 10)
            var trimmed = 0
            term.onNormalTrim = { trimmed += $0 }
            term.write((1...12).map { "\($0)\r\n" }.joined())
            if isAlternate { term.write("\u{1B}[?1049h\u{1B}[Htop\u{1B}[4;1Hend") }
            term.write("\u{1B}[2;3r\u{1B}[3;1Habcd")
            let first = isAlternate ? "top" : "10", last = isAlternate ? "end" : ""

            term.changeScrollback(to: 3)
            XCTAssertEqual(trimmed, 6)
            XCTAssertEqual(term.scrollback, 3)
            XCTAssertEqual(term.buffer.normal.length, 7)
            XCTAssertEqual(term.buffer.normal.getLine(0)?.translateToString(trimRight: true), Array("7".utf16))
            func screen() -> [String] {
                let buffer = term.buffer.active
                return (0..<4).map { String(decoding: buffer.getLine(buffer.baseY + $0)!.translateToString(trimRight: true), as: UTF16.self) }
            }
            XCTAssertEqual(screen().first, first)
            XCTAssertEqual(term.buffer.active.cursorX, 4)
            term.write("e")
            XCTAssertEqual(screen(), [first, "abcd", "e", last], "只有滚动区里的行往上滚")

            term.write("\u{1B}[r\u{1B}[?1049l")
            term.changeScrollback(to: 5)
            term.write("\u{1B}[4;1H" + (1...20).map { "\r\n\($0)" }.joined())
            XCTAssertEqual(term.buffer.normal.length, 9)
            term.changeScrollback(to: 0)
            XCTAssertEqual(term.buffer.normal.length, 4)
            XCTAssertEqual(screen(), ["17", "18", "19", "20"])
        }
    }

    /// 监听都装上，用过各种会登记回调的功能之后，整个引擎仍然能释放
    func testReleasesEverything() {
        weak var core: CoreTerminal?
        weak var line: BufferLine?
        autoreleasepool {
            let term = Terminal(cols: 6, rows: 3, scrollback: 4)
            term.onData = { _ in }
            term.onScroll = { _ in }
            term.onBufferChange = { _ in }
            term.onNormalTrim = { _ in }
            term.onNormalBufferReplaced = {}
            term.parser.registerCsiHandler(final: "m") { _ in false }
            term.write("\u{1B}]8;;http://a\u{1B}\\a\u{1B}[m\r\n\r\n\r\n\u{1B}[?1049h\u{1B}[c\u{1B}c")
            term.write("\u{1B}]8;;http://b\u{1B}\\b")
            term.scrollback = 2
            term.resize(cols: 8, rows: 4)
            core = term.core
            line = term.buffer.active.getLine(0)
            XCTAssertNotNil(core)
            XCTAssertNotNil(line)
        }
        XCTAssertNil(core)
        XCTAssertNil(line)
    }
}
