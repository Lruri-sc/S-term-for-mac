import Basics
import XCTest
@testable import TerminalHost

final class SettingsTests: XCTestCase {
    private lazy var home = temporaryHome()

    private func load() -> Settings { load(home) }

    private func load(_ home: TemporaryHome) -> Settings {
        let store = SettingsStore(homeDirectory: home.path)
        store.prepareConfigFile()
        return store.read().settings ?? Settings()
    }

    /// 各种写对写错的配置文件，读出来和原版一样
    func testMatchesOriginal() {
        // 和 generate.js 里建的目录树一样
        for file in ["up.png", "chloe-term/bg.png", "chloe-term/a b#c?d%.png", "chloe-term/中文.png", "chloe-term/sub/x"] { home.write("", to: file) }
        compare(Fixtures.node.settings) { row in
            home.write(row.file, to: "chloe-term/config.txt")
            var expected = row.settings
            expected.fontFamily = Fixtures.currentDefault(expected.fontFamily)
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

    /// 第一次运行写出来的文件，写法和原版一样（末尾没有换行）
    func testFirstLaunchWritesDefaultFile() {
        XCTAssertEqual(load(), Settings())
        XCTAssertEqual(home.read("chloe-term/config.txt"), #"""
            {
              "fontFamily": "\"Dudu Calligraphy\", \"Faraco Hand\", \"Sue Ellen Francisco\", sans-serif",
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
        XCTAssertEqual(load(other), Settings(), "配置文件的位置上是个目录")
        XCTAssertEqual(mistakes(other), ["the file can't be read"])
        let nowhere = SettingsStore(homeDirectory: "/nonexistent")
        nowhere.prepareConfigFile()
        XCTAssertEqual(nowhere.read(), SettingsStore.Reading())
    }

    /// 编码坏了的字节按 UTF-8 的规则换成 U+FFFD，不影响别的项
    func testInvalidUTF8() {
        home.write(Data("{\"fontFamily\":\"".utf8) + [0xFF, 0xE4, 0xB8] + Data("\",\"fontSize\":\"30px\"}".utf8), to: "chloe-term/config.txt")
        XCTAssertEqual(load().fontFamily, "\u{FFFD}\u{FFFD}")
        XCTAssertEqual(load().fontSize, "30px")
    }

    // MARK: 写错的地方

    private func mistakes(_ home: TemporaryHome) -> [String] { SettingsStore(homeDirectory: home.path).read().mistakes }

    private func mistakes(in text: String) -> [String] {
        home.write(text, to: "chloe-term/config.txt")
        return mistakes(home)
    }

    /// 都写对了就一句话都不说：默认的那一份，用得到的各种写法，空着的，旧名字，当注释用的
    func testCorrectFilesHaveNoMistakes() {
        XCTAssertEqual(mistakes(in: Settings.defaultFileContents), [])
        home.write("", to: "chloe-term/bg.png")
        for text in [
            "{}",
            ##"{"fontFamily": "\"Dudu Calligraphy\", \"Faraco Hand\", FZMiaoWu", "fontSize": "22px", "lineHeight": "1.3", "cursorWidth": "10px", "cursorHeight": "20px", "cursorTranslateY": "-5px", "color": "#000000", "backgroundColor": "#ffffff", "backgroundImage": ""}"##,
            #"{"fontSize": " 9.5px ", "lineHeight": 1.5, "cursorWidth": "0.5em", "cursorHeight": "calc(1em + 2px)", "cursorTranslateY": "0"}"#,
            #"{"textColor": "rgb(1 2 3 / 50%)", "backgroundColor": "white", "cursorColor": "currentcolor", "scrollback": 0, "backgroundImage": "bg.png"}"#,
            "{\"palette\": [\((0..<16).map { _ in "\"#A0b1C2\"" }.joined(separator: ","))], \"scrollback\": 1e9}",
            #"{"fontFamily": "", "fontSize": " ", "lineHeight": null, "cursorWidth": null, "cursorColor": "", "textColor": "", "backgroundColor": null, "scrollback": null, "palette": null}"#,
            #"{"//": "随便写点什么", "_old": {"fontSize": 3}, "": 1, "说明": "也算注释"}"#
        ] { XCTAssertEqual(mistakes(in: text), [], text) }
    }

    /// 一项写错只说那一项，其余照常
    func testWrongItems() {
        for (item, message) in [
            (#""fontFamily": 3"#, #"fontFamily must be a font list like "Menlo, monospace""#),
            (#""fontFamily": "Menlo,""#, #"fontFamily must be a font list like "Menlo, monospace""#),
            (#""fontFamily": "var(--x)""#, #"fontFamily must be a font list like "Menlo, monospace""#),
            (#""fontSize": 22"#, #"fontSize must look like "22px""#),
            (#""fontSize": "22pt""#, #"fontSize must look like "22px""#),
            (#""fontSize": "0px""#, #"fontSize must look like "22px""#),
            (#""lineHeight": "normal""#, "lineHeight must be a number like 1.3"),
            (#""lineHeight": "1.3x""#, "lineHeight must be a number like 1.3"),
            (#""lineHeight": 0"#, "lineHeight must be a number like 1.3"),
            (#""cursorWidth": "-1px""#, #"cursorWidth must be a length like "10px""#),
            (#""cursorHeight": 20"#, #"cursorHeight must be a length like "20px""#),
            (#""cursorTranslateY": "up""#, #"cursorTranslateY must be a length like "-5px""#),
            (##""cursorColor": "#12""##, ##"cursorColor must be a color like "#444444""##),
            (#""cursorColor": true"#, ##"cursorColor must be a color like "#444444""##),
            (#""textColor": "blck""#, ##"textColor must be a color like "#000000""##),
            (#""color": "blck""#, ##"color must be a color like "#000000""##),
            (#""backgroundColor": []"#, ##"backgroundColor must be a color like "#ffffff""##),
            (#""backgroundImage": 1"#, "backgroundImage must be the path of a picture"),
            (#""backgroundImage": "no.png""#, "backgroundImage not found: ~/chloe-term/no.png"),
            (#""backgroundImage": "~/bg.png""#, "backgroundImage not found: ~/chloe-term/~/bg.png"),
            (#""backgroundImage": "/no/such.png""#, "backgroundImage not found: /no/such.png"),
            ("\"backgroundImage\": \"/\(String(repeating: "x", count: 5000))\"", "backgroundImage not found: /" + String(repeating: "x", count: 199)),
            (#""scrollback": "1200""#, "scrollback must be a whole number like 1200"),
            (#""scrollback": 1.5"#, "scrollback must be a whole number like 1200"),
            (#""scrollback": -1"#, "scrollback must be a whole number like 1200"),
            (#""palette": "red""#, ##"palette must be a list of 16 colors like "#ff0000""##),
            (##""palette": ["#000000"]"##, "palette needs 16 colors, not 1"),
            ("\"palette\": [\((0..<16).map { $0 == 3 ? "\"#12345\"" : "\"#123456\"" }.joined(separator: ","))]", ##"palette color 4 must look like "#ff0000""##),
            (#""fontsize": "30px""#, #"unknown setting "fontsize""#)
        ] {
            let text = "{\"lineHeight\": 2, \"scrollback\": 77, \(item)}"
            XCTAssertEqual(mistakes(in: text), [message], text)
            XCTAssertEqual(item.contains("scrollback") ? load().lineHeight : String(load().scrollback), item.contains("scrollback") ? "2" : "77", "写对的照常生效")
        }
        XCTAssertEqual(mistakes(in: #"{"zoom": 1, "fontSize": 1, "scrollback": "", "Color": "red", "lineHeight": {}}"#), [
            #"fontSize must look like "22px""#, "lineHeight must be a number like 1.3", #"unknown setting "Color""#, #"unknown setting "zoom""#
        ])
    }

    /// 整份读不了的时候说清楚是第几行、怎么错的
    func testSyntaxErrors() {
        for (text, message) in [
            ("{\n  \"fontSize\": \"22px\"\n  \"lineHeight\": 1.3\n}", #"line 2: missing ",""#),
            ("{\n  \"fontSize\": \"22px\",\n  \"lineHeight\": 1.3,\n}", #"line 3: extra ",""#),
            ("{\r\n  \"palette\": [\"#000000\",\r\n  \"#111111\",\r\n]}", #"line 3: extra ",""#),
            ("{\"fontSize\": \"22px\",\n\n \"lineHeight\": 1.3\n\n", #"line 3: missing "}""#),
            ("{\"palette\": [\"#000000\", \"#111111\"}", #"line 1: missing "]""#),
            ("{\n \"fontSize\": 22px\n}", "line 2: text needs double quotes"),
            ("{\n \"textColor\": #000000\n}", "line 2: text needs double quotes"),
            ("{\n \"fontFamily\": Menlo\n}", "line 2: text needs double quotes"),
            ("{\n \"fontFamily\": \"\"Fira Code\", serif\"\n}", #"line 2: quotes inside text must be written as \""#),
            ("{\n \"fontFamily\": \"\"微软雅黑\"\"\n}", #"line 2: quotes inside text must be written as \""#),
            ("{\n \"fontSize\": \"22px,\n \"lineHeight\": 1\n}", "line 2: missing closing quote"),
            ("{\n fontSize: \"22px\"\n}", "line 2: names need double quotes"),
            ("{\n \"fontSize\" \"22px\"\n}", #"line 2: missing ":""#),
            ("{\n \"fontSize\":\n}", "line 3: missing value"),
            ("{\n \"fontSize\"： \"22px\"\n}", "line 2: replace ： with :"),
            ("{\n \"fontSize\": \"22px\"，\n \"lineHeight\": 1\n}", "line 2: replace ， with ,"),
            ("{\n “fontSize”: \"22px\"\n}", #"line 2: replace “ with ""#),
            ("{\n \"fontSize\": '22px'\n}", #"line 2: replace ' with ""#),
            ("{\n // 字号\n \"fontSize\": \"22px\"\n}", "line 2: comments are not allowed"),
            ("{\n \"fontSize\": \"22px\" /* 大一点 */\n}", "line 2: comments are not allowed"),
            ("{\n \"fontSize\": \"22px\"\n}\n}", "line 4: unexpected text after the end"),
            ("\"fontSize\": \"22px\"", #"line 1: missing "{""#),
            ("[]", #"line 1: missing "{""#),
            ("{\n\u{A0}\"fontSize\": \"22px\"}", "line 2: unexpected character U+00A0"),
            ("\u{FEFF}{}", "line 1: unexpected character U+FEFF"),
            (#"{"fontFamily": "a\qb"}"#, #"line 1: unknown escape \q"#),
            (#"{"fontFamily": "a\u12"}"#, #"line 1: \u needs four hex digits"#),
            (#"{"scrollback": -}"#, "line 1: bad number"),
            (#"{"lineHeight": .5}"#, "line 1: bad number"),
            (#"{"lineHeight":"#, "line 1: the file ends too early"),
            ("", "the file is empty"),
            (" \n\n", "the file is empty")
        ] {
            XCTAssertEqual(mistakes(in: text), [message], text)
            XCTAssertNil(SettingsStore(homeDirectory: home.path).read().settings, text)
        }
    }

    func testHexColor() {
        XCTAssertEqual(HexColor.parse("#12aBcD"), RGBA(rgb: 0x12ABCD))
        for text in ["12abcd", "#12abc", "#12abcde", "#12abcg", " #12abcd", "#12abcd\n", "#１２３４５６", ""] { XCTAssertNil(HexColor.parse(text), text) }
    }
}
