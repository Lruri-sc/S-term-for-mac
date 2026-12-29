import XCTest
@testable import TerminalEngine

/// 画出来是一个的 emoji，在格子里也是一个，占两列；别的文字照旧
final class EmojiTests: XCTestCase {
    /// 一行里的每个字，写成"字:宽度"
    private func cells(_ term: Terminal, row: Int = 0) -> [String] {
        guard let line = term.buffer.active.getLine(term.buffer.active.baseY + row) else { return [] }
        return (0..<line.length).filter { line.width($0) > 0 && !line.string($0).isEmpty }.map { "\(line.string($0)):\(line.width($0))" }
    }

    private func terminal(_ text: String, cols: Int = 20) -> Terminal {
        let term = Terminal(cols: cols, rows: 3, scrollback: 0)
        term.write(text)
        return term
    }

    func testSequencesAreOneCharacter() {
        let emoji = [
            "\u{26A0}\u{FE0F}", "\u{2714}\u{FE0F}", "\u{2139}\u{FE0F}", "\u{A9}\u{FE0F}", "\u{1F5D1}\u{FE0F}", "\u{2B50}\u{FE0F}",       // ⚠️ ✔️ ℹ️ ©️ 🗑️ ⭐️
            "\u{1F44D}\u{1F3FD}", "\u{261D}\u{1F3FD}", "\u{270C}\u{FE0F}\u{1F3FD}",                                              // 👍🏽 ☝🏽 ✌️🏽
            "\u{1F468}\u{200D}\u{1F4BB}", "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", "\u{2764}\u{FE0F}\u{200D}\u{1F525}",        // 👨‍💻 👨‍👩‍👧 ❤️‍🔥
            "\u{1F9D1}\u{1F3FB}\u{200D}\u{2764}\u{FE0F}\u{200D}\u{1F48B}\u{200D}\u{1F9D1}\u{1F3FF}",                              // 🧑🏻‍❤️‍💋‍🧑🏿
            "\u{1F3F3}\u{FE0F}\u{200D}\u{1F308}", "\u{1F3F3}\u{200D}\u{1F308}", "\u{1F1E8}\u{1F1F3}",                                // 🏳️‍🌈 🏳‍🌈 🇨🇳
            "\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}", "1\u{FE0F}\u{20E3}", "#\u{FE0F}\u{20E3}",            // 🏴󠁧󠁢󠁥󠁮󠁧󠁿 1️⃣ #️⃣
            "\u{1FA84}", "\u{1F972}", "\u{1FAE1}", "\u{1F6DC}", "\u{1F600}"                                                     // 🪄 🥲 🫡 🛜 😀
        ]
        for one in emoji {
            let whole = terminal("a\(one)b"), split = terminal("a")
            for scalar in (one + "b").unicodeScalars { split.write(String(scalar)) }
            for term in [whole, split] {
                XCTAssertEqual(cells(term), ["a:1", "\(one):2", "b:1"])
                XCTAssertEqual(term.buffer.active.cursorX, 4, one)
            }
        }
    }

    func testOtherTextIsLeftAlone() {
        for (text, expected) in [
            ("1\u{FE0F}2\u{20E3}", ["1\u{FE0F}:1", "2\u{20E3}:1"]),                                                            // 都不是键帽
            ("\u{26A0}\u{FE0E}\u{26A0}", ["\u{26A0}\u{FE0E}:1", "\u{26A0}:1"]),
            ("\u{2605}\u{FE0F}\u{4E2D}\u{FE0F}", ["\u{2605}\u{FE0F}:1", "\u{4E2D}\u{FE0F}:2"]),                                   // ★ 和汉字不是 emoji
            ("a\u{200D}\u{1F44D}a\u{1F3FD}", ["a\u{200D}:1", "\u{1F44D}:2", "a:1", "\u{1F3FD}:2"]),
            ("\u{1F1E8}\u{1F1F3}\u{1F1EF}\u{1F1F5}\u{1F1EB}", ["\u{1F1E8}\u{1F1F3}:2", "\u{1F1EF}\u{1F1F5}:2", "\u{1F1EB}:1"]),       // 国旗两个两个地配
            ("\u{1F600}\u{1F600}", ["\u{1F600}:2", "\u{1F600}:2"]),
            ("e\u{301}\u{915}\u{94D}\u{937}\u{93F}", ["e\u{301}:1", "\u{915}\u{94D}:1", "\u{937}:1", "\u{93F}:1"])
        ] {
            XCTAssertEqual(cells(terminal(text)), expected)
        }
        XCTAssertEqual(cells(terminal("\u{1F468}\u{1B}[m\u{1F3FD}")), ["\u{1F468}:2", "\u{1F3FD}:2"], "中间隔了控制序列")
    }

    /// 和系统的 Unicode 数据对一遍
    func testWidthsMatchUnicodeData() {
        var wrong: [String] = []
        for scalar in (0x80...0x1FFFF).lazy.compactMap(Unicode.Scalar.init) where scalar.properties.isEmoji {
            let isFlagLetter = (0x1F1E6...0x1F1FF).contains(scalar.value), isSkinTone = scalar.properties.isEmojiModifier
            let isWide = scalar.properties.isEmojiPresentation && !isFlagLetter
            if UnicodeVersion.emoji.wcwidth(scalar.value) != (isWide ? 2 : UnicodeVersion.v11.wcwidth(scalar.value)) { wrong.append(String(scalar.value, radix: 16)) }
            if !isFlagLetter, !isSkinTone, cells(terminal("\(scalar)\u{FE0F}")) != ["\(scalar)\u{FE0F}:2"] { wrong.append(String(scalar.value, radix: 16) + "+fe0f") }
        }
        XCTAssertEqual(wrong, [])
        let changed = (0..<UInt32(0x110000)).filter { UnicodeVersion.emoji.wcwidth($0) != UnicodeVersion.v11.wcwidth($0) }
        XCTAssertTrue(changed.allSatisfy { (0x1F6D6...0x1FAFF).contains($0) }, "除了新 emoji，宽度都和原来一样")
    }

    // MARK: 行尾和插入

    func testWideningAtTheEdge() {
        let term = terminal("abc\u{26A0}\u{FE0F}d", cols: 4)
        XCTAssertEqual(cells(term), ["a:1", "b:1", "c:1"], "占不下两列了，整个挪到下一行")
        XCTAssertEqual(cells(term, row: 1), ["\u{26A0}\u{FE0F}:2", "d:1"])

        // 关掉自动折行：放不下的不写，也不能弄坏前一个字
        for (text, expected) in [("abc\u{1F44D}\u{1F3FD}", ["a:1", "b:1", "c:1"]), ("a\u{4E2D}\u{1F468}\u{200D}\u{2640}\u{FE0F}", ["a:1", "\u{4E2D}:2"]),
                                 ("abc\u{26A0}\u{FE0F}\u{200D}\u{1F525}", ["a:1", "b:1", "c:1", "\u{26A0}:1"])] {
            let term = terminal("\u{1B}[?7l" + text, cols: 4)
            XCTAssertEqual(cells(term), expected)
            term.write("z")
            XCTAssertEqual(cells(term), expected.filter { !$0.hasPrefix("\u{26A0}") } + ["z:1"])
        }
    }

    func testWideningPushesTheRestInInsertMode() {
        XCTAssertEqual(cells(terminal("abc\r\u{1B}[4h\u{26A0}\u{FE0F}", cols: 6)), ["\u{26A0}\u{FE0F}:2", "a:1", "b:1", "c:1"])
    }

    func testRepeating() {
        XCTAssertEqual(cells(terminal("\u{1F44D}\u{1F3FD}\u{1B}[2b")), [String](repeating: "\u{1F44D}\u{1F3FD}:2", count: 3))
        XCTAssertEqual(cells(terminal("\u{1F1E8}\u{1F1F3}\u{1B}[b")), [String](repeating: "\u{1F1E8}\u{1F1F3}:2", count: 2))
    }

    /// 程序先问终端是不是按整个 emoji 算宽度
    func testModeReport() {
        let term = Terminal(cols: 10, rows: 1, scrollback: 0)
        var replies: [String] = []
        term.onData = { replies.append($0) }
        term.write("\u{1B}[?2027$p")
        XCTAssertEqual(replies, ["\u{1B}[?2027;3$y"])
    }
}
