import Raster
import RowLayout
import XCTest

/// 画出来的东西：图形铺满格子、底色接得上、选区和命中的底色
final class RowPaintingTests: XCTestCase {
    /// 一格的范围，设备像素
    private func cell(_ column: Int, of row: TestRow) -> CGRect {
        let scale = row.box.typesetter.devicePixelRatio, width = row.metrics.columnWidth * scale
        return CGRect(x: Double(column) * width, y: 0, width: width, height: row.metrics.rowHeight * scale)
    }

    private func isSolid(_ canvas: Canvas, _ area: CGRect) -> Bool {
        for y in Int(area.minY)..<Int(area.maxY) {
            let row = canvas.memory.advanced(by: y * canvas.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in Int(area.minX.rounded(.up))..<Int(area.maxX) where row[x] & 0xFFFFFF != 0 { return false }
        }
        return true
    }

    func testFullBlockFillsItsCell() {
        for scale in [1.0, 2, 3] {
            let row = TestRow("a█b", scale: scale), canvas = row.picture()
            XCTAssertTrue(isSolid(canvas, cell(1, of: row)), "缩放比 \(scale)")
        }
    }

    func testHalfBlocksSplitTheCell() {
        let row = TestRow("▀▄"), canvas = row.picture()
        let upper = cell(0, of: row), lower = cell(1, of: row), half = upper.height / 2
        XCTAssertTrue(isSolid(canvas, CGRect(x: upper.minX, y: 0, width: upper.width, height: half)))
        XCTAssertTrue(canvas.isBlank(in: CGRect(x: upper.minX, y: half, width: upper.width - 1, height: half)))
        XCTAssertTrue(isSolid(canvas, CGRect(x: lower.minX, y: half, width: lower.width, height: half)))
        XCTAssertTrue(canvas.isBlank(in: CGRect(x: lower.minX + 1, y: 0, width: lower.width - 1, height: half)))
    }

    /// 竖线从格子顶画到底，上下两行才连得起来
    func testVerticalLineReachesBothEdges() {
        let row = TestRow("│"), canvas = row.picture(), area = cell(0, of: row)
        for y in [0, area.height - 1] { XCTAssertFalse(canvas.isBlank(in: CGRect(x: 0, y: y, width: area.width, height: 1))) }
    }

    func testInvisibleText() {
        XCTAssertTrue(TestRow("\u{1B}[8mhidden").picture().isBlank(in: CGRect(x: 0, y: 0, width: 1520, height: 58)))
    }

    func testSelectionAndMatchesArePainted() throws {
        let row = TestRow("one two three"), end = try XCTUnwrap(row.box.boundingRect(12..<13)).maxX * 2
        let gap = CGRect(x: end + 1, y: 0, width: 4, height: 58)
        XCTAssertTrue(row.picture().isBlank(in: gap))

        var selected = RowOverlay()
        selected.selection = .init(start: RowPosition(node: 0, offset: 4), end: nil)
        XCTAssertFalse(row.picture(overlay: selected).isBlank(in: gap), "一直选到下一行的，行尾多垫一个空格宽")

        var matched = RowOverlay()
        matched.matches = [4..<7]
        let word = try XCTUnwrap(row.box.boundingRect(4..<7)), canvas = row.picture(overlay: matched)
        XCTAssertFalse(canvas.isBlank(in: CGRect(x: word.minX * 2 + 1, y: word.minY * 2 + 1, width: 2, height: 2)))
        XCTAssertTrue(canvas.isBlank(in: gap))
    }

    /// 伸出行框的笔画、下划线要算进去，不然挪动光标时会擦不干净
    func testInkOverflowCoversEverythingPainted() {
        for text in ["plain", "gjpqy", "Ågl̥", "\u{1B}[4:3mgjy"] {
            let overflow = TestRow(text).box.inkOverflow
            XCTAssertGreaterThanOrEqual(overflow.top, 0)
            XCTAssertGreaterThanOrEqual(overflow.bottom, 0)
        }
    }
}
