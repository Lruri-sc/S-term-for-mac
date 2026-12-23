import Basics
import CoreText
import XCTest
@testable import TextStack

final class ShapingTests: XCTestCase {
    private func widths(_ result: ShapeResult) -> [Double] { result.runs.flatMap(\.advances).map { Double($0) / 65536 } }

    // MARK: 字距、连字

    func testLetterSpacingFollowsEveryCharacter() throws {
        let plain = try Fixtures.font().shape("abc"), spaced = try Fixtures.font(letterSpacing: 3).shape("abc")
        XCTAssertEqual(spaced.width, plain.width + 9, accuracy: 1e-3)
        for (a, b) in zip(widths(plain), widths(spaced)) { XCTAssertEqual(b, a + 3, accuracy: 1e-4) }
    }

    func testLetterSpacingDisablesLigatures() throws {
        XCTAssertEqual(try Fixtures.font("\"Hoefler Text\"").shape("ffi").glyphs.count, 1)
        XCTAssertEqual(try Fixtures.font("\"Hoefler Text\"", letterSpacing: 1).shape("ffi").glyphs.count, 3)
    }

    /// 连写的文种不加字距，不然字母会断开
    func testLetterSpacingSkipsCursiveScripts() throws {
        let plain = try Fixtures.font("Menlo"), spaced = try Fixtures.font("Menlo", letterSpacing: 5), text = Array("سلام".utf16)
        XCTAssertEqual(plain.shape(text, 0, text.count, isRightToLeft: true).width, spaced.shape(text, 0, text.count, isRightToLeft: true).width)
    }

    func testKerning() throws {
        let font = try Fixtures.font("Helvetica")
        XCTAssertLessThan(font.shape("AV").width, font.shape("A").width + font.shape("V").width - 1)
    }

    /// 位置要和 CoreText 画的一样。这款字体里，这个记号的锚点排在锚点表的最前面，偏移是 0
    func testMarkWhoseAnchorsComeFirst() throws {
        let font = try Fixtures.font("\"Arial Hebrew\""), text = Array("\u{5D1}\u{5B0}".utf16)
        try XCTSkipUnless(font.primaryFace.name == "ArialHebrew")
        let run = try XCTUnwrap(font.shape(text, 0, 2, isRightToLeft: true).runs.first)
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, "\u{5D1}\u{5B0}" as CFString, [kCTFontAttributeName: font.primaryFace.ctFont] as CFDictionary))
        let expected = try XCTUnwrap((CTLineGetGlyphRuns(line) as? [CTRun])?.first)
        var glyphs = [CGGlyph](repeating: 0, count: 2), points = [CGPoint](repeating: .zero, count: 2)
        CTRunGetGlyphs(expected, CFRange(), &glyphs)
        CTRunGetPositions(expected, CFRange(), &points)
        XCTAssertEqual(run.glyphs, glyphs)
        var pen = 0.0
        for i in 0..<2 {
            XCTAssertEqual(pen + run.offsets[i].dx, points[i].x, accuracy: 0.5)
            pen += Double(run.advances[i]) / 65536
        }
    }

    /// 缩写线拉长了盖在后面的词上，自己不占宽度
    func testSyriacAbbreviationCoversTheWord() throws {
        let font = try Fixtures.font("\"Noto Sans Syriac\""), word = Array("\u{72B}\u{71F}\u{72B}\u{71F}\u{72B}\u{71F}".utf16)
        try XCTSkipUnless(font.primaryFace.name.hasPrefix("NotoSansSyriac"))
        let plain = font.shape(word, 0, word.count, isRightToLeft: true), marked = font.shape([0x70F] + word, 0, word.count + 1, isRightToLeft: true)
        XCTAssertEqual(marked.width, plain.width, accuracy: 0.01)
        var pen = 0.0, line: [Double] = []
        for run in marked.runs {
            for i in run.glyphs.indices {
                if run.characters[i] == 0 { line.append(pen + run.offsets[i].dx) }
                pen += Double(run.advances[i]) / 65536
            }
        }
        XCTAssertGreaterThan(line.count, 5, "中间的几截要重复")
        XCTAssertEqual(try XCTUnwrap(line.min()), 0, accuracy: 1)
        XCTAssertLessThan(try XCTUnwrap(line.max()), Double(plain.width))
    }

    /// 太长的文字 CoreText 不肯一口气排，分成几截排的结果要和一个词一个词排的一样
    func testVeryLongText() throws {
        for (family, word, isRightToLeft) in [("Kohinoor Devanagari", "\u{915}\u{94D}\u{937}\u{93F}", false), ("Noto Sans NKo", "\u{7D2}\u{7DE}\u{7CF} ", true)] {
            let font = try Fixtures.font("\"\(family)\""), count = 4000
            let one = Array(word.utf16), all = Array(String(repeating: word, count: count).utf16)
            let short = font.shape(one, 0, one.count, isRightToLeft: isRightToLeft), long = font.shape(all, 0, all.count, isRightToLeft: isRightToLeft)
            XCTAssertFalse(short.glyphs.contains(0), family)
            XCTAssertEqual(long.glyphs, Array(repeatElement(short.glyphs, count: count).joined()), family)
            XCTAssertEqual(long.runs.flatMap(\.advances), Array(repeatElement(short.runs.flatMap(\.advances), count: count).joined()), family)
            let characters = long.runs.flatMap(\.characters)
            XCTAssertEqual(characters, isRightToLeft ? characters.sorted(by: >) : characters.sorted(), family)
        }
    }

    // MARK: 插入点

    func testCaretsSplitLigatureEvenly() throws {
        let result = try Fixtures.font("\"Hoefler Text\"").shape("ffi"), third = result.width / 3
        for (caret, expected) in zip(result.caretPositions(in: Array("ffi".utf16)), [0, third, third * 2, result.width]) { XCTAssertEqual(caret, expected, accuracy: 0.001) }
    }

    /// 插入点落在一个字素中间时，按要求算到前头或后头
    func testCaretsInsideCluster() throws {
        let text = Array("e\u{301}x".utf16), result = try Fixtures.font("Menlo").shape("e\u{301}x"), advance = result.width / 2
        XCTAssertEqual(result.caretPositions(in: text), [0, 0, advance, advance * 2])
        XCTAssertEqual(result.caretPositions(in: text, midCluster: .end), [0, advance, advance, advance * 2])
        for offset in 0...3 { XCTAssertEqual(result.caretPosition(offset, in: text), result.caretPositions(in: text)[offset]) }
    }

    func testRightToLeft() throws {
        let text = Array("שלום".utf16), result = try Fixtures.font("Menlo").shape(text, 0, 4, isRightToLeft: true)
        XCTAssertEqual(result.runs.flatMap(\.characters), [3, 2, 1, 0])
        let carets = result.caretPositions(in: text)
        XCTAssertEqual(carets[0], result.width, accuracy: 0.001)
        XCTAssertEqual(carets[4], 0)
        XCTAssertEqual(carets, carets.sorted(by: >))
    }

    /// 只整形一部分时，字母的写法仍然看左右接着什么
    func testContextOutsideTheRange() throws {
        let font = try Fixtures.font("Menlo"), text = Array("ببب".utf16)
        let alone = font.shape("ب").glyphs, middle = font.shape(text, 1, 2, isRightToLeft: true).glyphs
        XCTAssertNotEqual(alone, middle)
        XCTAssertEqual(font.shape(text, 0, 3, isRightToLeft: true).glyphs[1...1], middle[...])
    }

    /// 标了可以断开的地方，断开各自整形，宽度加起来不变
    func testSafeToBreakPositions() throws {
        for (family, string) in [("Helvetica", "AVAVA To Ty. Wax"), ("\"Hoefler Text\"", "office fjord waffle"), ("Menlo", "नमस्ते दुनिया हिन्दी")] {
            let font = try Fixtures.font(family), text = Array(string.utf16), whole = font.shape(text, 0, text.count)
            var safe = 0
            for run in whole.runs {
                for (character, isSafe) in zip(run.characters, run.safeToBreak) where isSafe && character > 0 {
                    safe += 1
                    let parts = font.shape(text, 0, Int(character)).width + font.shape(text, Int(character), text.count).width
                    XCTAssertEqual(parts, whole.width, accuracy: 0.001, "\(string) 断在 \(character)")
                }
            }
            XCTAssertGreaterThan(safe, 2)
            XCTAssertTrue(whole.runs.contains { $0.safeToBreak.contains(false) }, "\(string) 该有断不得的地方")
        }
    }

    // MARK: 特殊字符

    func testInvisibleCharactersTakeNoSpace() throws {
        let font = try Fixtures.font(), expected = font.shape("ab").width
        for character in ["\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}", "\u{AD}", "\u{200E}", "\u{FE0F}"] {
            XCTAssertEqual(font.shape("a\(character)b").width, expected, accuracy: 0.001, character.unicodeScalars.map { String($0.value, radix: 16) }.joined())
        }
    }

    func testNoBreakSpaceIsAsWideAsSpace() throws { XCTAssertEqual(try Fixtures.font().shape("\u{A0}").width, try Fixtures.font().shape(" ").width) }

    func testTabStops() throws {
        let font = try Fixtures.font("Menlo"), interval = font.spaceWidth * 8
        XCTAssertEqual(font.shapeTabs(1, at: 0).width, interval, accuracy: 0.001)
        XCTAssertEqual(font.shapeTabs(1, at: 10).width, interval - 10, accuracy: 0.001)
        XCTAssertEqual(font.shapeTabs(3, at: 10).width, interval * 3 - 10, accuracy: 0.001)
        XCTAssertEqual(font.shapeTabs(1, at: interval - 1).width, interval + 1, accuracy: 0.001, "离制表位不到半个空格就再跳一格")
        XCTAssertEqual(font.shapeTabs(0, at: 0).width, 0)
    }

    /// 全角标点挨在一起时挤掉一半；行首、行尾也各有规则
    func testPunctuationTrimming() throws {
        let font = try Fixtures.font("\"PingFang SC\""), em = Float(44), text = Array("中（（中））中".utf16)
        XCTAssertEqual(font.shape("中（").width, em * 2)
        XCTAssertEqual(font.shape(text, 0, text.count).width, em * 6)
        XCTAssertEqual(font.shape("（", isLineStart: true).width, em)
        XCTAssertEqual(font.shape("）", trimsLineEnd: true).width, em / 2)
    }

    /// 印度系文字里夹着看不见的字、控制字符，不能把前后的字母变成缺字的方框
    func testIndicTextWithForeignCharacters() throws {
        let font = try Fixtures.font()
        for string in ["\u{A14}\u{FE0F}", "\u{928}\u{E007F}", "\u{928}\u{200B}\u{928}", "\u{985}\u{1B}\u{986}", "\u{1F1E8}\u{A2F}"] {
            let runs = font.shape(string).runs.filter { !$0.face.name.hasPrefix("Dudu") }
            XCTAssertFalse(runs.isEmpty)
            for run in runs where run.face.name.contains("Kohinoor") || run.face.name.contains("Mukta") { XCTAssertFalse(run.glyphs.contains(0), string) }
        }
        XCTAssertEqual(font.shape("\u{25CC}\u{940}").glyphs, font.shape("\u{940}").glyphs, "自己写了虚线圈就不再垫一个")
    }

    /// 阿拉伯数字符号不算字母，两边的字母不能隔着它连起来
    func testArabicLettersDoNotJoinAcrossNumberSign() throws {
        let font = try Fixtures.font("Menlo"), text = Array("م\u{600}ح".utf16)
        XCTAssertEqual(font.shape(text, 0, 1, isRightToLeft: true).glyphs, font.shape("م").glyphs)
        XCTAssertEqual(font.shape(text, 2, 3, isRightToLeft: true).glyphs, font.shape("ح").glyphs)
    }

    func testHyphen() throws { XCTAssertEqual(try Fixtures.font("Menlo").hyphen.width, try Fixtures.font("Menlo").shape("\u{2010}").width) }

    // MARK: 什么都不能崩

    /// 屏幕上的文字是别的程序输出的，可能是任何东西
    func testSurvivesAnything() throws {
        let zalgo = "a" + String(repeating: "\u{301}\u{323}", count: 4000)
        for string in ["", "\u{0}", "\u{7F}\u{85}", "\u{2028}", "\u{FFFF}", zalgo, String(repeating: "\u{93E}", count: 500), String(repeating: "\u{200D}", count: 500)] {
            XCTAssertTrue(try Fixtures.font().shape(string).width.isFinite)
        }
        XCTAssertEqual(try Fixtures.font().shape([0xD800, 0x61, 0xDC00], 0, 3).runs.map { $0.end - $0.start }.reduce(0, +), 3)
    }

    /// 随机拼的文字：每个字都有着落，下标单调，插入点不出界
    func testRandomTextKeepsInvariants() throws {
        let blocks: [ClosedRange<UInt32>] = [
            0x20...0x7E, 0x0...0x1F, 0xA0...0x24F, 0x300...0x36F, 0x400...0x4FF, 0x590...0x6FF, 0x900...0xDFF, 0xE00...0xEFF, 0x1000...0x11FF, 0x1780...0x18AF,
            0x2000...0x206F, 0x2100...0x27BF, 0x3000...0x30FF, 0x4E00...0x4FFF, 0xAC00...0xADFF, 0xD800...0xDFFF, 0xE000...0xE0FF, 0xFE00...0xFFFF,
            0x1F1E6...0x1F64F, 0x1F900...0x1FAFF, 0xE0000...0xE01EF
        ]
        let fonts = try [Fixtures.userFamilies, "Menlo", "\"Hoefler Text\"", "system-ui"].map { try Fixtures.font($0) } + [Fixtures.font(letterSpacing: 1.5)]
        var random = SeededGenerator(state: 20)
        for round in 0..<600 {
            let palette = (0..<3).map { _ in blocks.randomElement(using: &random)! }
            var text: [UInt16] = []
            for _ in 0..<Int.random(in: 1...30, using: &random) {
                let character = UInt32.random(in: palette.randomElement(using: &random)!, using: &random)
                text += Unicode.Scalar(character).map { Array(String($0).utf16) } ?? [UInt16(character)]
            }
            let font = fonts.randomElement(using: &random)!, isRightToLeft = Bool.random(using: &random)
            let result = font.shape(text, 0, text.count, isRightToLeft: isRightToLeft)
            let codes = text.map { String($0, radix: 16) }.joined(separator: " ")
            XCTAssertEqual(result.runs.reduce(0) { $0 + $1.end - $1.start }, text.count, "\(round)：\(codes)")
            let characters = result.runs.flatMap(\.characters)
            XCTAssertEqual(characters, characters.sorted(by: isRightToLeft ? (>) : (<)), "\(round)：\(codes)")
            for caret in result.caretPositions(in: text) { XCTAssertTrue(caret >= -0.01 && caret <= result.width + 0.01, "\(round)：\(codes)") }
        }
    }
}

final class CanvasTests: XCTestCase {
    private func measure(_ text: String, _ families: String = "Helvetica") throws -> Double { try XCTUnwrap(Fixtures.library.stack(families)).measureText(text, cssSize: 22) }

    func testUsesCSSPixels() throws {
        XCTAssertEqual(try measure("m", "Menlo"), Double(try Fixtures.font("Menlo", scale: 1).shape("m").width), accuracy: 1e-6)
        XCTAssertEqual(try measure(""), 0)
    }

    /// 空白一律当空格；词和词分开整形，之间没有字距
    func testWordsAreMeasuredSeparately() throws {
        XCTAssertEqual(try measure("a\tb\nc"), try measure("a b c"))
        XCTAssertEqual(try measure("T o"), try measure("T") + measure(" ") + measure("o"), accuracy: 1e-5)
        XCTAssertLessThan(try measure("To"), try measure("T") + measure("o"))
    }
}

private extension TextFont {
    func shape(_ text: String, isLineStart: Bool = false, trimsLineEnd: Bool = false) -> ShapeResult {
        let units = Array(text.utf16)
        return shape(units, 0, units.count, isLineStart: isLineStart, trimsLineEnd: trimsLineEnd)
    }
}

/// 每次跑都一样的随机数
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
