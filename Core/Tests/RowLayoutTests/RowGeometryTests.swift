import RowLayout
import XCTest

/// 量测、光标位置、鼠标指着哪个字
final class RowGeometryTests: XCTestCase {
    // MARK: 量测

    func testMetrics() {
        let metrics = TestRow.typesetter().metrics
        XCTAssertEqual(metrics.columnWidth, 11, accuracy: 0.01)
        XCTAssertEqual(metrics.rowHeight, 33)
        XCTAssertEqual(metrics.lineBoxHeight, 29)
        XCTAssertEqual(TestRow.typesetter(scale: 1).metrics.rowHeight, 32, "一倍屏上对齐到偶数个像素")
    }

    /// 锚定行没有外边距，自己占满一整个行距，上下才接得上
    func testRowsShareOnePitch() {
        for text in ["plain", "│ box │", "\u{1B}[44mblue\u{1B}[K", ""] {
            let box = TestRow(text).box
            XCTAssertEqual(box.height + 2 * box.margin, 33, text)
        }
    }

    func testLongRowWraps() {
        let box = TestRow(String(repeating: "W", count: 80), cols: 80).box
        XCTAssertGreaterThan(box.height, 50)
        box.setGeometry(width: 760, alternate: true)
        box.fitToWidth()
        XCTAssertEqual(box.height, 29, "备用屏里缩小了塞进一行")
    }

    // MARK: 字在哪

    func testLettersAreInOrder() throws {
        let row = TestRow("The quick 中文 brown")
        var end = 0.0
        for index in 0..<row.box.text.count {
            let rect = try XCTUnwrap(row.box.boundingRect(index..<index + 1))
            XCTAssertEqual(rect.minX, end, accuracy: 0.05)
            end = rect.maxX
        }
    }

    /// 指着每个字，都应该说是这个字、这一列。线框字符的字形比格子宽，会伸到后面的字底下，所以指着靠左的地方
    func testPointingAtLetters() throws {
        for text in ["The quick brown fox", "ab中文cd", "│ box │ text", "\u{1B}[41mred\u{1B}[0m plain 中"] {
            let row = TestRow(text), line = try XCTUnwrap(row.line)
            for index in 0..<row.box.text.count where row.box.text[index] != 0x20 && row.box.text[index] != 0xA0 {
                let rect = try XCTUnwrap(row.box.boundingRect(index..<index + 1)), x = rect.minX + 2
                XCTAssertEqual(row.box.textIndex(atX: x, y: rect.midY), index, "\(text) 第 \(index) 个字")
                XCTAssertEqual(row.box.column(atX: x, y: rect.midY, line: line, cols: 40), line.column(ofTextIndex: index, cols: 40), "\(text) 第 \(index) 个字")
            }
        }
    }

    /// 行尾之后的空白按列宽接着数
    func testPointingPastTheEnd() throws {
        let row = TestRow("abc"), end = try XCTUnwrap(row.box.boundingRect(0..<3)).maxX
        XCTAssertEqual(row.box.column(atX: end + 2.5 * row.metrics.columnWidth, y: 10, line: row.line, cols: 40), 5)
        XCTAssertNil(row.box.textIndex(atX: end + 30, y: 10))
    }

    // MARK: 光标

    func testCursorAfterText() throws {
        let row = TestRow("ab中文")
        let spot = row.box.cursorSpot(line: row.line, cursorX: 6)
        XCTAssertEqual(spot.x, try XCTUnwrap(row.box.boundingRect(0..<4)).maxX, accuracy: 0.05)
        XCTAssertNil(spot.glyph)
    }

    func testCursorOnAWideLetter() throws {
        let row = TestRow("中文")
        for column in 0...1 {
            let spot = row.box.cursorSpot(line: row.line, cursorX: column)
            XCTAssertEqual(spot.x, 0)
            XCTAssertEqual(spot.glyph?.text, Array("中".utf16))
        }
    }

    /// 锚定行：文字上跟着字走，框线上按网格，文字后面隔着空列就从文字末尾按空格数
    func testCursorInAnchoredRows() throws {
        let row = TestRow("│ iiiiii"), columnWidth = row.metrics.columnWidth
        XCTAssertEqual(row.box.cursorSpot(line: row.line, cursorX: 0).x, 0)
        let end = try XCTUnwrap(row.box.boundingRect(0..<row.box.text.count)).maxX
        XCTAssertEqual(row.box.cursorSpot(line: row.line, cursorX: 8).x, end, accuracy: 0.5)
        XCTAssertGreaterThan(8 * columnWidth - end, 20, "窄字母比网格窄得多，光标不能停在网格列上")
        XCTAssertEqual(row.box.cursorSpot(line: row.line, cursorX: 11).x, end + row.box.typesetter.builder.spacesWidth(3), accuracy: 0.5)
    }

    func testCursorShapes() throws {
        let row = TestRow("abc"), spot = row.box.cursorSpot(line: row.line, cursorX: 1)
        row.box.setCursor(CursorStyle(width: 10, height: 20, translateY: -5, color: .black, shape: .block), at: spot)
        XCTAssertEqual(row.box.cursorRect?.size, CGSize(width: 10, height: 20))
        XCTAssertEqual(row.box.cursorText, Array("b".utf16))
        row.box.setCursor(CursorStyle(width: 10, height: 20, translateY: 0, color: .black, shape: .underline), at: spot)
        XCTAssertEqual(row.box.cursorRect?.height, 3)
        XCTAssertEqual(row.box.cursorText, [])
        row.box.setCursor(nil, at: spot)
        XCTAssertNil(row.box.cursorRect)
    }

    // MARK: 没有字的行

    /// 只有零宽字符、又带底色：一个字都没有，但还是按锚定行占位
    func testRowWithoutGlyphs() {
        let row = TestRow("\u{1B}[41m\u{200B}")
        XCTAssertNil(row.box.boundingRect(0..<1))
        XCTAssertNil(row.box.textIndex(atX: 5, y: 5))
        XCTAssertEqual(row.box.insertionPoint(atX: 5, y: 5).position, RowPosition(node: 0, offset: 0))
        XCTAssertEqual(row.box.cursorSpot(line: row.line, cursorX: 0).x, 0)
        XCTAssertEqual(row.box.height + 2 * row.box.margin, 33)
    }
}
