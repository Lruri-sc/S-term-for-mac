import XCTest
@testable import TextStack

/// 和原版量来的数据逐字对照：字体、每个字的左右边缘、总宽、measureText、行高
final class MeasuredTests: XCTestCase {
    /// 随包字体和方正喵呜，在哪台机器上都该一样
    func testBundledFonts() throws {
        try Fixtures.needMiaoWu()
        try compare(Fixtures.load("bundled"))
    }

    /// 系统字体每个版本都可能变，回退到哪一款还看系统语言，所以只在量数据的那种环境里比
    func testSystemFonts() throws {
        try Fixtures.needMiaoWu()
        let data = try Fixtures.load("system")
        guard ProcessInfo.processInfo.operatingSystemVersionString.contains(try XCTUnwrap(data.system)), Locale.preferredLanguages.first == data.language else {
            throw XCTSkip("系统版本或语言和量数据时不同")
        }
        try compare(data)
    }

    private func compare(_ data: MeasuredData) throws {
        for item in data.cases {
            let stack = try XCTUnwrap(Fixtures.library.stack(item.family))
            let font = stack.font(cssSize: item.size, scale: item.scale, bold: item.bold, italic: item.italic, letterSpacing: item.letterSpacing ?? 0)
            let name = "\(item.family) \(item.size)@\(item.scale) \(item.bold ? "粗" : "")\(item.italic ? "斜" : "")"
            XCTAssertEqual(font.metrics.ascent + font.metrics.descent, item.height, name)
            for line in item.lines {
                let row = Row(line.text, font, isRightToLeft: line.isRightToLeft ?? false)
                XCTAssertLessThanOrEqual(abs(row.width - line.width), 1, "\(name) 总宽：\(line.text)")
                XCTAssertEqual(row.glyphCounts, line.fonts, "\(name) 字体：\(line.text)")
                assertEqual(row.edges, line.edges, "\(name) \(line.text)")
                if let width = line.canvasWidth {
                    XCTAssertEqual(stack.measureText(line.text, cssSize: item.size, bold: item.bold, italic: item.italic), width, accuracy: 1e-3, "\(name) measureText：\(line.text)")
                }
            }
        }
        for item in data.metrics {
            let metrics = try Fixtures.font(item.family, size: item.size, bold: item.bold, italic: item.italic).metrics
            XCTAssertEqual([metrics.ascent, metrics.descent, metrics.lineSpacing], [item.ascent, item.descent, item.lineSpacing], "\(item.family) \(item.size)")
        }
        for item in data.fragments {
            let units = Array(item.text.utf16)
            let result = try Fixtures.font(item.family, size: item.size).shape(units, item.start, item.end, isLineStart: true, trimsLineEnd: item.trimsEnd)
            assertEqual(result.edges(in: units), item.edges, "\(item.family) 折行：\(item.text) \(item.start)..<\(item.end)")
        }
    }

    private func assertEqual(_ edges: [Int], _ expected: [Int], _ message: String) {
        guard edges.count == expected.count else { return XCTFail("\(message)：\(edges.count) 个，应有 \(expected.count) 个") }
        // 原版自己算出来也有 1/64 像素的出入：矩形要先换成 CSS px 再换回来
        if let i = edges.indices.first(where: { abs(edges[$0] - expected[$0]) > 1 }) { XCTFail("\(message)：第 \(i / 2) 个字 \(edges[i])，应为 \(expected[i])") }
    }
}
