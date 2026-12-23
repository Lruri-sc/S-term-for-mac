import XCTest
@testable import TerminalEngine

/// 边缘情况：内容不能丢、不能错位，程序给的数再离谱也不能卡住、不能一直占内存。
/// 前三条改尺寸的毛病 xterm.js 自己也有，这里没有照搬。
final class EdgeCaseTests: XCTestCase {
    private func text(_ line: BufferLine?, trimRight: Bool = true) -> String {
        line.map { String(decoding: $0.translateToString(trimRight: trimRight), as: UTF16.self) } ?? "nil"
    }

    /// 屏幕上的各行
    private func rows(_ term: Terminal) -> [String] {
        let buffer = term.buffer.active
        return (buffer.baseY..<buffer.baseY + term.rows).map { text(buffer.getLine($0)) }
    }

    // MARK: 改尺寸

    /// 历史满了以后一下子变窄很多：横在裁剪处的那一段多出来的行，不能盖掉最底下的几行
    func testNarrowingKeepsTheLastRows() {
        for length in stride(from: 100, through: 400, by: 50) {
            for cols in stride(from: 20, through: 110, by: 10) {
                let term = Terminal(cols: 120, rows: 10, scrollback: 50)
                for _ in 0..<80 { term.write(String(repeating: "x", count: length) + "\r\n") }
                term.write("last line\r\nprompt % ")
                term.resize(cols: cols, rows: 10)
                XCTAssertEqual(Array(rows(term).suffix(2)), ["last line", "prompt % "], "\(length) 个字符，变成 \(cols) 列")
            }
        }
    }

    /// 窗口刚开就进了全屏程序：备用屏还是按 30 行建的，存得下几行历史。这时把窗口拉高，屏幕上的行一行都不能少
    func testGrowingTheAlternateScreenKeepsEveryRow() {
        let term = Terminal(cols: 80, rows: 30)
        term.resize(cols: 40, rows: 6)
        term.write("\u{1B}[?1049h\u{1B}[H" + (0..<12).map { "row \($0)" }.joined(separator: "\r\n"))
        term.write("\u{1B}[2;4H\u{1B}7\u{1B}[3;1H")
        term.resize(cols: 40, rows: 28)
        let buffer = term.buffer.active
        XCTAssertEqual(buffer.length, buffer.baseY + 28)
        XCTAssertEqual(Array(rows(term).prefix(7)), (6..<12).map { "row \($0)" } + [""])
        term.write("*\u{1B}8*\u{1B}[28;1Hbottom")
        XCTAssertEqual(rows(term)[1], "row*7")
        XCTAssertEqual(rows(term)[2], "*ow 8")
        XCTAssertEqual(rows(term)[27], "bottom")
    }

    /// 回滚设成 0 再变窄：放不下的行从头上丢掉，光标还在自己那一行
    func testNarrowingWithoutScrollback() {
        let term = Terminal(cols: 40, rows: 6, scrollback: 0)
        term.write(String(repeating: "x", count: 39) + "\r\n" + String(repeating: "y", count: 39) + "\r\n$ ")
        term.resize(cols: 10, rows: 6)
        XCTAssertEqual(term.buffer.active.baseY, 0)
        term.write("ls")
        XCTAssertEqual(rows(term).last, "$ ls")
        XCTAssertEqual(rows(term)[term.buffer.active.cursorY], "$ ls")
    }

    // MARK: 链接

    private func link(_ uri: String, _ text: String) -> String { "\u{1B}]8;;\(uri)\u{1B}\\\(text)\u{1B}]8;;\u{1B}\\" }

    private func linkIds(_ term: Terminal, _ row: Int) -> [Int] {
        let line = term.buffer.active.getLine(term.buffer.active.baseY + row)!
        return (0..<term.cols).map { line.attributes($0).urlId }.filter { $0 != 0 }
    }

    /// 标记跟着行走：插入、删除、滚动、裁剪之后，还看得见的链接都查得到，看不见的都销了
    func testLinksFollowTheirRows() {
        let term = Terminal(cols: 20, rows: 5, scrollback: 3)
        for i in 0..<30 {
            term.write(link("http://\(i)", "link \(i)"))
            if i % 3 == 0 { term.write("\u{1B}[2L") }
            if i % 7 == 0 { term.write("\u{1B}[1;3r\u{1B}[3;1H\n\u{1B}[r\u{1B}[5;1H") }
            if i % 5 == 0 { term.write("\u{1B}[2;1H\u{1B}[M\u{1B}[5;1H") }
            term.write("\r\n")
        }
        let buffer = term.buffer.active
        for y in 0..<buffer.length {
            let line = buffer.getLine(y)!
            let text = text(line)
            guard text.hasPrefix("link ") else { continue }
            XCTAssertEqual(term.linkURI(id: line.attributes(0).urlId), "http://" + text.dropFirst(5))
        }
        XCTAssertNil(term.linkURI(id: 1))
    }

    /// 在同一行上反复重画链接：盖掉的要销号，还看得见的不能误销
    func testRedrawnLinksAreReleased() {
        let term = Terminal(cols: 20, rows: 4)
        term.write(link("http://kept", "kept") + "\r\n")
        for i in 0..<20_000 { term.write("\r" + link("http://\(i)", "status") + "\u{1B}[K") }
        XCTAssertEqual(term.linkURI(id: linkIds(term, 0)[0]), "http://kept")
        XCTAssertEqual(term.linkURI(id: linkIds(term, 1)[0]), "http://19999")
        XCTAssertLessThan((1...20_010).filter { term.linkURI(id: $0) != nil }.count, 5000)
    }

    /// 复位换掉两个缓冲区，之前的链接也要销号
    func testResetReleasesLinks() {
        let term = Terminal(cols: 20, rows: 4)
        for i in 0..<10_000 { term.write("\u{1B}c" + link("http://\(i)", "x")) }
        XCTAssertLessThan((1...10_000).filter { term.linkURI(id: $0) != nil }.count, 5000)
        XCTAssertEqual(term.linkURI(id: linkIds(term, 0)[0]), "http://9999")
    }

    /// 每行一条链接时，滚动的代价不能跟着历史里的链接数涨
    func testScrollingPastManyLinksIsFast() {
        let term = Terminal(cols: 20, rows: 4, scrollback: 50_000)
        let start = Date()
        for i in 0..<100_000 { term.write(link("http://\(i)", "x") + "\r\n") }
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
        XCTAssertNil(term.linkURI(id: 49_990))
        XCTAssertEqual(term.linkURI(id: 50_010), "http://50009")
    }

    // MARK: 程序给的数

    /// CSI b 的次数再大也马上返回，屏幕和真打那么多次一样
    func testHugeRepeatCount() {
        for (text, cols) in [("a", 10), ("中", 11), ("a", 7), ("e\u{301}", 9)] {
            let repeated = Terminal(cols: cols, rows: 3, scrollback: 5), typed = Terminal(cols: cols, rows: 3, scrollback: 5)
            repeated.write("ab" + text + "\u{1B}[100003b")
            typed.write("ab" + String(repeating: text, count: 100_004))
            for y in 0..<8 {
                XCTAssertEqual(self.text(repeated.buffer.active.getLine(y), trimRight: false), self.text(typed.buffer.active.getLine(y), trimRight: false))
            }
            XCTAssertEqual(repeated.buffer.active.cursorX, typed.buffer.active.cursorX)
            let start = Date()
            repeated.write(text + "\u{1B}[2147483647b")
            XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        }
    }

    /// 一格里叠上几万个组合字符，再重复打印。乱码艺术字一格有四十来个，要都留着
    func testPiledCombiningMarksStayBounded() {
        let term = Terminal(cols: 20, rows: 4)
        term.write("a" + String(repeating: "\u{301}", count: 50_000) + "b")
        let line = term.buffer.active.getLine(0)!
        XCTAssertEqual(line.string(0).unicodeScalars.first, "a")
        XCTAssertLessThan(line.string(0).utf16.count, 70)
        XCTAssertEqual(line.string(1), "b")
        term.write("\rc" + String(repeating: "\u{301}", count: 50_000) + "\u{1B}[2147483647b")
        XCTAssertEqual(term.buffer.active.length, 1204)

        let art = "z" + String(repeating: "\u{301}\u{316}\u{334}", count: 15)
        term.write("\u{1B}[H" + art)
        XCTAssertEqual(term.buffer.active.getLine(term.buffer.active.baseY)!.string(0), art)
    }
}
