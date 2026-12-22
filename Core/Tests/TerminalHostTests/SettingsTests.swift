import Basics
import XCTest
@testable import TerminalHost

final class SettingsTests: XCTestCase {
    private lazy var home = temporaryHome()

    private func load() -> Settings { SettingsStore(homeDirectory: home.path).load() }

    /// 各种写对写错的配置文件，读出来和原版一样
    func testMatchesOriginal() {
        // 和 generate.js 里建的目录树一样
        for file in ["up.png", "chloe-term/bg.png", "chloe-term/a b#c?d%.png", "chloe-term/中文.png", "chloe-term/sub/x"] { home.write("", to: file) }
        compare(Fixtures.node.settings) { row in
            home.write(row.file, to: "chloe-term/config.txt")
            var expected = row.settings
            expected.scrollback = min(expected.scrollback, Settings.maximumScrollback)
            expected.palette = expected.palette?.map { $0.lowercased() }
            let actual = summary(load())
            return actual == expected ? nil : "\(row.file)\n  → \(actual)\n  应为 \(expected)"
        }
    }

    private func summary(_ settings: Settings) -> NodeFixtures.Settings.Result {
        .init(fontFamily: settings.fontFamily, fontSize: settings.fontSize, lineHeight: settings.lineHeight, cursorWidth: settings.cursorWidth,
              cursorHeight: settings.cursorHeight, cursorTranslateY: settings.cursorTranslateY, textColor: settings.textColor,
              backgroundColor: settings.backgroundColor, backgroundImage: settings.backgroundImage?.replacingOccurrences(of: home.path, with: "~") ?? "",
              scrollback: Double(settings.scrollback), palette: settings.palette?.map { String(format: "#%06x", $0.rgb) }, cursorColor: settings.cursorColor)
    }

    // MARK: 文件和目录

    /// 第一次运行写出来的文件和原版逐字节相同（末尾没有换行）
    func testFirstLaunchWritesDefaultFile() {
        XCTAssertEqual(load(), Settings())
        XCTAssertEqual(home.read("chloe-term/config.txt"), #"""
            {
              "fontFamily": "\"Faraco Hand\", \"Sue Ellen Francisco\", sans-serif",
              "fontSize": "22px",
              "lineHeight": "1.3",
              "cursorWidth": "10px",
              "cursorHeight": "20px",
              "cursorTranslateY": "-5px",
              "textColor": "#000000",
              "backgroundColor": "#ffffff",
              "backgroundImage": "",
              "scrollback": 1200
            }
            """#)
        XCTAssertEqual(load(), Settings(), "写出来的文件自己要读得回来")
    }

    func testLegacyFileIsCopied() {
        home.write("{\"fontSize\": \"31px\"}\n", to: "Strange-term/config.txt")
        chmod(home.path + "/Strange-term/config.txt", 0o600)
        XCTAssertEqual(load().fontSize, "31px")
        XCTAssertEqual(home.read("chloe-term/config.txt"), "{\"fontSize\": \"31px\"}\n")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: home.path + "/chloe-term/config.txt")[.posixPermissions] as? Int, 0o600)
        XCTAssertNotNil(home.read("Strange-term/config.txt"), "旧文件留着")
    }

    func testCurrentFileWinsOverLegacy() {
        home.write("{\"fontSize\": \"31px\"}", to: "Strange-term/config.txt")
        home.write("{\"fontSize\": \"32px\"}", to: "chloe-term/config.txt")
        XCTAssertEqual(load().fontSize, "32px")
        XCTAssertEqual(home.read("chloe-term/config.txt"), "{\"fontSize\": \"32px\"}")
    }

    /// 配置写不进去、读不出来都不能妨碍开窗口
    func testUnusableFilesFallBackToDefaults() {
        home.write("", to: "chloe-term")
        XCTAssertEqual(load(), Settings(), "目录的位置上是个文件")
        let other = temporaryHome()
        other.write("", to: "chloe-term/config.txt/x")
        XCTAssertEqual(SettingsStore(homeDirectory: other.path).load(), Settings(), "配置文件的位置上是个目录")
        XCTAssertEqual(SettingsStore(homeDirectory: "/nonexistent").load(), Settings())
    }

    /// 编码坏了的字节按 UTF-8 的规则换成 U+FFFD，不影响别的项
    func testInvalidUTF8() {
        home.write(Data("{\"fontFamily\":\"".utf8) + [0xFF, 0xE4, 0xB8] + Data("\",\"fontSize\":\"30px\"}".utf8), to: "chloe-term/config.txt")
        XCTAssertEqual(load().fontFamily, "\u{FFFD}\u{FFFD}")
        XCTAssertEqual(load().fontSize, "30px")
    }

    func testHexColor() {
        XCTAssertEqual(HexColor.parse("#12aBcD"), RGBA(rgb: 0x12ABCD))
        for text in ["12abcd", "#12abc", "#12abcde", "#12abcg", " #12abcd", "#12abcd\n", "#１２３４５６", ""] { XCTAssertNil(HexColor.parse(text), text) }
    }
}
