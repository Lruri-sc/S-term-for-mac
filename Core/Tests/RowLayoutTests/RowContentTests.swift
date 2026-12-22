import RowLayout
import XCTest

/// 一行归到哪一类：自然排版，还是按网格锚定
final class RowContentTests: XCTestCase {
    private func layout(_ text: String) -> RowContent { TestRow(text).box.content }

    /// 普通文字不拆成一格一格的，按字体自己的宽度排
    func testPlainTextFlows() {
        guard case .flow(let nodes) = layout("plain text 中文").layout else { return XCTFail("应当是流式行") }
        XCTAssertEqual(nodes, [.text(Array("plain text 中文".utf16), .plain)])
    }

    func testBlankRow() {
        XCTAssertEqual(layout(""), .blank)
        XCTAssertEqual(layout("   "), .blank, "只有没有底色的空格，等于空行")
    }

    /// 制表符、方块要上下左右接得上，得钉在网格上
    func testBoxDrawingIsAnchored() throws {
        guard case .anchored(let nodes) = layout("│ abc │").layout else { return XCTFail("应当是锚定行") }
        let columnWidth = TestRow("").metrics.columnWidth
        XCTAssertEqual(nodes.filter(\.isCell).map(\.column), [0, 6])
        XCTAssertEqual(nodes.filter(\.isCell).map(\.left), [0, 6 * columnWidth])
        XCTAssertEqual(nodes.filter { !$0.isCell }.map { String(decoding: $0.text, as: UTF16.self).trimmingCharacters(in: .whitespaces) }, ["abc"], "框里的文字是完整的一段")
    }

    func testPartialBackgroundIsAnchored() {
        let content = layout("ab \u{1B}[41mred\u{1B}[0m cd")
        XCTAssertTrue(content.isAnchored)
        XCTAssertTrue(content.isCollapsed)
    }

    /// 整行一个底色：文字照常流式，底色铺在行上
    func testUniformBackgroundFlows() {
        let content = layout("\u{1B}[42mERASED\u{1B}[K")
        XCTAssertFalse(content.isAnchored)
        XCTAssertTrue(content.isCollapsed)
        XCTAssertNotEqual(content.background, .unset)
    }

    /// 行尾带反显、下划线的空格是看得见的，不能当空白去掉
    func testVisibleTrailingSpaces() {
        XCTAssertTrue(layout("> \u{1B}[7m \u{1B}[27m").isAnchored)
        guard case .flow(let nodes) = layout("abc\u{1B}[4m     \u{1B}[24m").layout else { return XCTFail("应当是流式行") }
        XCTAssertEqual(nodes.last?.text.count, 5)
    }

    func testStyles() {
        guard case .flow(let nodes) = layout("\u{1B}[1mB\u{1B}[22;3mI\u{1B}[23;4:3mU\u{1B}[24;9mS\u{1B}[29;38;5;196mR").layout else { return XCTFail("应当是流式行") }
        let styles = nodes.map(\.style)
        XCTAssertEqual(styles.count, 5)
        XCTAssertTrue(styles[0].isBold)
        XCTAssertTrue(styles[1].isItalic)
        XCTAssertTrue(styles[2].hasUnderline)
        XCTAssertEqual(styles[2].lineStyle, .wavy)
        XCTAssertTrue(styles[3].hasStrikethrough)
        XCTAssertEqual(styles[4].foreground, .rgb(0xFF0000))
    }

    func testCustomPalette() {
        XCTAssertEqual(Palette(Array(repeating: 0x123456, count: 16))[1], 0x123456)
        XCTAssertEqual(Palette()[1], 0xFF0000)
        XCTAssertEqual(Palette(Array(repeating: 0x123456, count: 16))[196], 0xFF0000, "色立方不受影响")
    }
}
