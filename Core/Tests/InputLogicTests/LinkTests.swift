import XCTest
@testable import InputLogic

final class LinkTests: XCTestCase {
    /// 每行：第几行、从第几个字符到第几个字符，点上去都得到同一个网址、同样的几段下划线
    func testLinkUnderPointerMatchesOriginal() throws {
        var screen = FakeScreen()
        try compare(with: "links") { row in
            switch row[0] {
            case "rows": screen = FakeScreen()
            case "row": screen.append(row.text(2)!, signature: row.text(3), isWrapped: row.flag(1))
            case "osc":
                let ids = row[1].split(separator: ",").map { Int($0)! }
                let columns = Hyperlink.columns(around: row.int(2), columnCount: ids.count) { ids[$0] }
                return columns == row.int(3)...(row.int(4) - 1) ? nil : "\(columns)"
            default:
                for offset in row.int(2)..<row.int(3) {
                    let link = link(in: screen, row: row.int(1), offset: offset)
                    if link?.url != row.text(4) || describe(link?.spans ?? []) != row[5] { return "第 \(offset) 个字符：\(readable(link?.url)) \(describe(link?.spans ?? []))" }
                }
            }
            return nil
        }
    }

    // MARK: 原版测试里点名的场景

    func testPunctuationAfterURLIsNotPartOfIt() {
        let screen = FakeScreen(["see https://example.com/path?x=1, and (https://example.org/wiki/A_(b)).", "ftp://example.com/x", "│ https://example.com/in-box │"])
        XCTAssertEqual(url(in: screen, row: 0, offset: 4), "https://example.com/path?x=1")
        XCTAssertEqual(url(in: screen, row: 0, offset: 45), "https://example.org/wiki/A_(b)")
        XCTAssertNil(url(in: screen, row: 0, offset: 1))
        XCTAssertNil(url(in: screen, row: 0, offset: 32), "逗号不算网址")
        XCTAssertNil(url(in: screen, row: 1, offset: 8), "只认 http / https")
        XCTAssertEqual(url(in: screen, row: 2, offset: 10), "https://example.com/in-box")
    }

    /// 每退一个括号都重数一遍的话，十万个要几秒，指针每动一下就卡一次
    func testThousandsOfBracketsAfterURL() {
        for (open, close) in [("(", ")"), ("[", "]")] {
            let text = utf16("http://a/\(open)b" + String(repeating: close, count: 100_000)), start = Date()
            XCTAssertEqual(URLDetector.url(at: 3, in: text), 0..<12, "配上的那个留着")
            XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        }
    }

    func testSpansOfALongWrappedLine() {
        let lengths = [3, 0, 5, 4, 0, 0, 7]
        let screen = FakeScreen(lengths.enumerated().map { ($0.offset == 0 ? "" : "↩") + String(repeating: "x", count: $0.element) })
        let line = LogicalLine(containing: 3, in: screen), rows = zip(lengths.indices, lengths).flatMap { row, length in (0..<length).map { (row, $0) } }
        for start in 0...line.text.count {
            for end in start...line.text.count {
                let covered = line.spans(of: start..<end).flatMap { span in span.range.map { (span.row, $0) } }
                XCTAssertTrue(covered.elementsEqual(rows[start..<end], by: ==), "\(start)..<\(end)")
            }
        }
    }

    func testWrappedURLIsOneLink() {
        let screen = FakeScreen(["go https://example.com/averylong", "↩paththatwraps end"])
        for (row, offset) in [(0, 5), (1, 3)] {
            let link = link(in: screen, row: row, offset: offset)
            XCTAssertEqual(link.map { String(decoding: $0.url, as: UTF16.self) }, "https://example.com/averylongpaththatwraps")
            XCTAssertEqual(link?.spans, [RowSpan(row: 0, range: 3..<32), RowSpan(row: 1, range: 0..<13)])
        }
    }

    /// 网址正好到行尾、后面是空格：不能把折到下一行的单词拼进来
    func testURLEndsAtTheUndrawnSpaceBeforeTheWrap() {
        var screen = FakeScreen()
        screen.append(utf16("https://example.org/path"), signature: utf16("https://example.org/path "), isWrapped: false)
        screen.append(utf16("word"), isWrapped: true)
        XCTAssertEqual(url(in: screen, row: 0, offset: 0), "https://example.org/path")
    }

    func testSoftWrapKeepsExactlyTheSpacesThatWereWritten() {
        for count in 1...3 {
            var screen = FakeScreen()
            screen.append(utf16("left"), signature: utf16("left" + String(repeating: " ", count: count)), isWrapped: false)
            screen.append(utf16("right"), isWrapped: true)
            XCTAssertEqual(LogicalLine(containing: 1, in: screen).text, utf16("left" + String(repeating: " ", count: count) + "right"))
        }
        // 宽字整体换到下一行：行尾那一格没写过东西，不补空格
        XCTAssertEqual(LogicalLine(containing: 0, in: FakeScreen(["中文", "↩字"])).text, utf16("中文字"))
    }

    func testHyperlinkCoversNeighbouringCellsWithTheSameID() {
        let ids = [0, 3, 3, 3, 0, 3]
        XCTAssertEqual(Hyperlink.columns(around: 2, columnCount: ids.count) { ids[$0] }, 1...3)
        XCTAssertEqual(Hyperlink.columns(around: 5, columnCount: ids.count) { ids[$0] }, 5...5)
    }

    private func link(in screen: FakeScreen, row: Int, offset: Int) -> (url: [UInt16], spans: [RowSpan])? {
        let line = LogicalLine(containing: row, in: screen)
        guard let index = line.index(row: row, offset: offset), let range = URLDetector.url(at: index, in: line.text) else { return nil }
        return (Array(line.text[range]), line.spans(of: range))
    }

    private func url(in screen: FakeScreen, row: Int, offset: Int) -> String? {
        link(in: screen, row: row, offset: offset).map { String(decoding: $0.url, as: UTF16.self) }
    }
}
