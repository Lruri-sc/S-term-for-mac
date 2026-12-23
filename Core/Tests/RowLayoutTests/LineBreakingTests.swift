import Basics
import XCTest
@testable import RowLayout

/// 折行和它要用的整形结果：输出再怪也不能越算越久、越存越多
final class LineBreakingTests: XCTestCase {
    /// 数一数整形了多少个字
    private final class CountingFont: InlineFont {
        private let font: InlineFont
        private(set) var shapedCount = 0

        init(_ font: InlineFont) { self.font = font }

        var size: Double { font.size }
        var ascent: Int { font.ascent }
        var descent: Int { font.descent }
        var spaceWidth: Double { font.spaceWidth }
        var hyphen: ShapedText { font.hyphen }

        func shape(_ text: [UInt16], _ start: Int, _ end: Int, isRTL: Bool, edge: LineEdge) -> ShapedText {
            shapedCount += end - start
            return font.shape(text, start, end, isRTL: isRTL, edge: edge)
        }
    }

    /// 泰文记号堆在一个字上时各占各的宽度，前面又都能断开；一个一个往回试的话，每试一次都要全部重新整形
    func testPileOfMarks() {
        let text = Array(("x \u{E01}" + String(repeating: "\u{E47}", count: 1000) + " end").utf16)
        let font = CountingFont(TestRow.typesetter().font(bold: false, italic: false, size: 22, letterSpacing: 0))
        let paragraph = InlineParagraph([.text(text, font: font, isSpan: false, needsAccurateEnd: false)], wraps: true)
        let layout = InlineLayout(paragraph, width: LayoutUnit(1600), lineHeight: LayoutUnit(60), strut: font)
        XCTAssertGreaterThan(layout.lines.count, 1)
        XCTAssertLessThan(font.shapedCount, text.count * 40)
    }

    /// 每一格都以消元音符号收尾，整行没有一处能安全断开；每折一行都把剩下的全部重新整形的话，这一行要十几秒
    func testRowWithoutSafeBreaks() {
        let cell = "\u{B95}" + String(repeating: "\u{BCD}", count: 63), text = Array(String(repeating: cell, count: 100).utf16)
        let font = CountingFont(TestRow.typesetter().font(bold: false, italic: false, size: 22, letterSpacing: 0))
        let paragraph = InlineParagraph([.text(text, font: font, isSpan: false, needsAccurateEnd: false)], wraps: true)
        let layout = InlineLayout(paragraph, width: LayoutUnit(1600), lineHeight: LayoutUnit(60), strut: font)
        XCTAssertGreaterThan(layout.lines.count, 1)
        XCTAssertLessThan(font.shapedCount, text.count * 8)
    }

    /// 每收一点字距就是一款新字体，留着的结果要合起来算
    func testShapedTextsHaveOneLimit() {
        let typesetter = TestRow.typesetter()
        for spacing in 0..<30 {
            let font = typesetter.font(bold: false, italic: false, size: 22, letterSpacing: Double(spacing) / 100)
            for number in 0..<400 {
                let text = Array(String(number).utf16)
                _ = font.shape(text, 0, text.count, isRTL: false, edge: .none)
            }
        }
        XCTAssertLessThanOrEqual(typesetter.shapedTexts.count, ShapedTextCache.mostKept)
        let font = typesetter.font(bold: false, italic: false, size: 22, letterSpacing: 0), text = Array("abc".utf16)
        XCTAssertTrue(font.shape(text, 0, 3, isRTL: false, edge: .none) === font.shape(text, 0, 3, isRTL: false, edge: .none))
    }
}
