import XCTest
@testable import TextStack

final class FontFamilyListTests: XCTestCase {
    private func parse(_ css: String) -> [FontFamily]? { FontFamilyList.parse(css) }

    func testNames() {
        XCTAssertEqual(parse("Menlo"), [.named("Menlo")])
        XCTAssertEqual(parse("  Faraco   Hand , 'Menlo' "), [.named("Faraco Hand"), .named("Menlo")])
        XCTAssertEqual(parse("\"Dudu Calligraphy\", 方正喵呜_GBK"), [.named("Dudu Calligraphy"), .named("方正喵呜_GBK")])
        XCTAssertEqual(parse("\"  two  spaces \""), [.named("  two  spaces ")], "引号里的空格原样保留")
        XCTAssertEqual(parse("/* 注释 */ Menlo/**/"), [.named("Menlo")])
    }

    func testEscapes() {
        XCTAssertEqual(parse("\\4d enlo"), [.named("Menlo")])
        XCTAssertEqual(parse("\"\\\"q\\\"\""), [.named("\"q\"")])
        XCTAssertEqual(parse("a\\,b"), [.named("a,b")])
    }

    /// 通用族不分大小写；加了引号、或者只是名字的一部分，就是普通名字
    func testGenericFamilies() {
        XCTAssertEqual(parse("Sans-Serif, MONOSPACE"), [.generic(.sansSerif), .generic(.monospace)])
        XCTAssertEqual(parse("\"serif\""), [.named("serif")])
        XCTAssertEqual(parse("My serif"), [.named("My serif")])
        XCTAssertEqual(parse("system-ui"), [.generic(.systemUI)])
        XCTAssertEqual(parse("ui-monospace, -apple-system"), [.named("ui-monospace"), .named("-apple-system")], "Blink 不认这两个关键字")
    }

    func testInvalidListsAreRejectedAsAWhole() {
        for css in ["", " ", ",", "Menlo,", ",Menlo", "Menlo,,Monaco", "1abc", "inherit", "Default", "serif x", "Menlo !important", "var(--x)", "Menlo; x", "\"a\" b", "a \"b\"", "\"换\n行\""] {
            XCTAssertNil(parse(css), css)
        }
        XCTAssertNotNil(parse("inherit x"), "保留字后面还有别的词就是普通名字")
    }

    func testUnclosedQuoteRunsToTheEnd() {
        XCTAssertEqual(parse("\"Menlo, serif"), [.named("Menlo, serif")])
    }
}
