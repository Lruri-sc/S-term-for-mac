import XCTest
@testable import TextStack

final class FontSelectionTests: XCTestCase {
    private func primary(_ families: String, bold: Bool = false, italic: Bool = false) throws -> String {
        try Fixtures.font(families, bold: bold, italic: italic).primaryFace.name
    }

    func testBundledFontsMatchIgnoringCase() throws { XCTAssertEqual(try primary("\"dudu CALLIGRAPHY\""), "Dudu_Calligraphy") }

    /// 方正喵呜不随 app 带，装了的人用哪个名字都行
    func testMiaoWuKeepsItsNames() throws {
        try Fixtures.needMiaoWu()
        for name in ["FZMiaoWu", "fzmiaowu-gbk", "方正喵呜_GBK"] { XCTAssertEqual(try primary(name), "FZMWK--GBK1-0") }
    }

    /// 随包字体是当网页字体注册的，没有声明粗体、斜体，要的时候一律合成
    func testBundledFontsSynthesizeStyles() throws {
        let regular = try Fixtures.font().primaryFace, both = try Fixtures.font(bold: true, italic: true).primaryFace
        XCTAssertEqual([regular.syntheticBold, regular.syntheticItalic, both.syntheticBold, both.syntheticItalic], [false, false, true, true])
        XCTAssertEqual(regular.name, both.name)
    }

    func testSystemFontsUseRealStyles() throws {
        let face = try Fixtures.font("Menlo", bold: true, italic: true).primaryFace
        XCTAssertEqual(face.name, "Menlo-BoldItalic")
        XCTAssertFalse(face.syntheticBold || face.syntheticItalic)
        XCTAssertEqual(try primary("menlo"), "Menlo-Regular")
        XCTAssertEqual(try primary("Menlo-Bold"), "Menlo-Bold", "全名、PostScript 名也能用")
        XCTAssertEqual(try primary("monospace"), "Menlo-Regular")
    }

    func testUnknownFamiliesAreSkipped() throws {
        XCTAssertEqual(try primary("NoSuchFont, \"还是没有\", Menlo"), "Menlo-Regular")
        XCTAssertFalse(try primary("NoSuchFont").isEmpty)
    }

    func testSameParametersGiveTheSameObject() throws {
        let stack = try XCTUnwrap(Fixtures.library.stack("Menlo"))
        let font = stack.font(cssSize: 13, scale: 2)
        XCTAssertTrue(font === stack.font(cssSize: 13, scale: 2))
        XCTAssertFalse(font === stack.font(cssSize: 13, scale: 1))
        XCTAssertFalse(font === stack.font(cssSize: 13, scale: 2, bold: true))
        XCTAssertFalse(font === stack.font(cssSize: 13, scale: 2, letterSpacing: 1))
        XCTAssertTrue(font.shape("a").runs[0].face === font.shape("b").runs[0].face)
    }

    func testInvalidListGivesNoStack() { XCTAssertNil(Fixtures.library.stack("Menlo,")) }

    /// 图标字体接在每个列表的末尾，配置里不用写
    func testIconFontIsAlwaysAppended() throws { XCTAssertEqual(try Fixtures.font("Menlo").shape("a\u{F120}").fontNames, ["Menlo-Regular", "SymbolsNFM"]) }

    func testWorksWithoutBundledFonts() throws {
        for directory in [nil, URL(fileURLWithPath: "/nonexistent")] {
            let library = FontLibrary(bundledFonts: directory, locale: TextLocale("zh-CN"))
            XCTAssertEqual(try XCTUnwrap(library.stack("Menlo")).font(cssSize: 22, scale: 2).primaryFace.name, "Menlo-Regular")
        }
    }

    func testFallbackPicksOneFontPerCharacter() throws {
        try Fixtures.needMiaoWu()
        let result = try Fixtures.font().shape("a中\u{E0B0}b")
        XCTAssertEqual(result.fontNames, ["Dudu_Calligraphy", "FZMWK--GBK1-0", "SymbolsNFM", "Dudu_Calligraphy"])
        XCTAssertEqual(result.runs.map { $0.start..<$0.end }, [0..<1, 1..<2, 2..<3, 3..<4])
    }

    /// 都没有的字用主字体的 .notdef，不会不见
    func testMissingCharacterShowsNotdefOfPrimaryFont() throws {
        let result = try Fixtures.font().shape("\u{10FFFE}")
        XCTAssertEqual(result.fontNames, ["Dudu_Calligraphy"])
        XCTAssertEqual(result.glyphs, [0])
        XCTAssertGreaterThan(result.width, 0)
    }

    func testEmojiPresentation() throws {
        let font = try Fixtures.font(), emoji = "AppleColorEmoji"
        XCTAssertEqual(font.shape("\u{1F600}").fontNames, [emoji])
        XCTAssertEqual(font.shape("\u{2764}\u{FE0F}").fontNames, [emoji], "U+FE0F 要彩色")
        XCTAssertFalse(font.shape("\u{2764}\u{FE0E}").fontNames.contains(emoji), "U+FE0E 要文字样式")
        XCTAssertFalse(font.shape("1").fontNames.contains(emoji))
        for sequence in ["1\u{FE0F}\u{20E3}", "\u{1F1E8}\u{1F1F3}", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "\u{1F44D}\u{1F3FD}", "\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}"] {
            let result = font.shape(sequence)
            XCTAssertEqual(result.fontNames, [emoji], sequence)
            XCTAssertEqual(result.runs[0].advances.filter { $0 != 0 }.count, 1, "\(sequence) 要合成一个")
        }
    }

    /// 样式表里能写出来的字号都不能崩；太大的截到 10000
    func testExtremeSizes() throws {
        for size in [0, -3, Double.nan] { XCTAssertLessThan(try Fixtures.font(size: size).shape("a中").width, 0.01) }
        for size in [1e6, Double.infinity] { XCTAssertEqual(try Fixtures.font(size: size, scale: 1).size, 10000) }
        XCTAssertEqual(try Fixtures.font(size: 17.337, scale: 1).size, 17.33, accuracy: 1e-5, "只留两位小数")
    }
}
