import CoreText
import Foundation
import XCTest
@testable import TextStack

/// 坏字体：表里的个数、偏移都不可信。认不出来没关系，不能卡住、崩掉或者吃光内存
final class DamagedFontTests: XCTestCase {
    private let locale = TextLocale("zh-CN")

    /// 换掉随包字体里的几张表，再走一遍完整的整形
    private func shape(_ text: String, replacing tables: [String: [UInt8]]) throws -> [UInt32] {
        var file = try FontFile(Fixtures.fonts.appendingPathComponent("Dudu_Calligraphy.ttf"))
        for (tag, data) in tables { file[tag] = data }
        let font = try XCTUnwrap(file.font()), program = FontProgram(font)
        let sized = SizedFont(Typeface(font, program: program, isBundled: false), size: FontSize(css: 22, scale: 2), syntheticBold: false, syntheticItalic: false, locale: locale)
        let buffer = ShapingBuffer(), units = Array(text.utf16)
        buffer.fill(units, 0..<units.count, isRightToLeft: false)
        let key = ShapePlan.Key(script: tag("latn"), isRightToLeft: false, languages: locale.openTypeLanguages, features: .text(disablesLigatures: false, trimsPunctuation: false))
        Shaper(buffer: buffer, font: sized.shaping, plan: program.plan(key, coordinates: []), variationGlyph: { _, _ in nil }).run()
        return (0..<buffer.count).map { buffer.info[$0].codepoint }
    }

    private func glyph(_ character: UniChar) throws -> Int {
        var glyph = CGGlyph(), character = character
        CTFontGetGlyphsForCharacters(try XCTUnwrap(FontFile(Fixtures.fonts.appendingPathComponent("Dudu_Calligraphy.ttf")).font()), &character, &glyph, 1)
        return Int(glyph)
    }

    // MARK: 替换

    /// 反向子表和普通子表混在一张扩展查找表里，会原地打转
    func testMixedExtensionLookupIsIgnored() throws {
        let a = try glyph(0x61), b = try glyph(0x62)
        let single = be16(1, 6, 1) + coverage([b]), reverse = be16(1, 12, 0, 0, 1, a) + coverage([a])
        for subtables in [[(1, single), (8, reverse)], [(8, reverse), (1, single)]] {
            let lookup = lookup(7, subtables.map { be16(1, $0.0) + be32(8) + $0.1 })
            XCTAssertEqual(try shape("ab", replacing: ["GSUB": layoutTable([lookup])]), [UInt32(a), UInt32(b)])
        }
    }

    /// 每张查找表都把一个字换成几千个
    func testGrowthIsLimited() throws {
        let a = try glyph(0x61), copies = 6000
        let grow = lookup(2, [be16(1, 8, 1, 14) + coverage([a]) + be16(copies) + [[UInt8]](repeating: be16(a), count: copies).flatMap { $0 }])
        XCTAssertLessThanOrEqual(try shape("aaa", replacing: ["GSUB": layoutTable([grow, grow, grow])]).count, 16384)
    }

    /// 状态机停在原地，每次多插一个字形
    func testEndlessInsertionStops() throws {
        let states = be16(0, 0, 0, 0, 0, 0, 0, 0), entry = be16(0, 0x4000 | 1 << 5, 0, 0xFFFF)
        let body = be32(4, 20, 28, 44, 52) + be16(8, 0, 0, 0) + states + entry + be16(1, 1)
        let morx = be16(2, 0) + be32(1) + be32(1, 28 + body.count, 0, 1) + be32(12 + body.count, 5, 1) + body
        XCTAssertLessThanOrEqual(try shape("abc", replacing: ["morx": morx]).count, 16384)
    }

    // MARK: 个数

    func testAnnouncedCountsAreNotTrusted() throws {
        let plain = try shape("abc", replacing: [:])
        XCTAssertEqual(try shape("abc", replacing: ["kern": be32(0x10000, 0x4000_0000) + be32(8, 0)]), plain)
        XCTAssertEqual(try shape("abc", replacing: ["morx": be16(2, 0) + be32(1) + be32(1, 16, 0xFFFF_FFFF, 0)]), plain)
    }

    /// 几千张子表指着同一张大覆盖表：每个数都没越界，全看完却要几千万步
    func testSharedCoverageIsNotReadForever() {
        let count = 4000, glyphs = Array(0..<6000)
        let lookup = be16(1, 0, count) + [[UInt8]](repeating: be16(6 + count * 2), count: count).flatMap { $0 } + be16(1, 6, 0) + coverage(glyphs)
        let bytes = layoutTable([lookup])
        bytes.withUnsafeBufferPointer { bytes in
            let table = LayoutTable(FontData(base: bytes.baseAddress!, count: bytes.count), isSubstitution: true, markSetCount: 0)
            XCTAssertLessThanOrEqual(table.lookup(0)!.subtables.count * glyphs.count, bytes.count * 64)
        }
    }

    // MARK: 数值

    func testWideLookupValues() {
        let bytes = be16(10, 8, 5, 1) + be32(0x7FFF_FFFF, 0xFFFF_FFFE)
        bytes.withUnsafeBufferPointer { bytes in
            let lookup = AppleLookup(FontData(base: bytes.baseAddress!, count: bytes.count), glyphCount: 100)
            XCTAssertEqual(lookup.value(5), 0xFFFF_FFFE)
            XCTAssertNil(lookup.value(6))
        }
    }

    /// 表被截断的字体，CoreText 会报出 NaN 的行高
    func testMetricsAreAlwaysFinite() throws {
        let url = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/Skia.ttf")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path))
        var file = try FontFile(url)
        file["hhea"] = Array(try XCTUnwrap(file["hhea"]).prefix(27))
        let metrics = FontMetrics(try XCTUnwrap(file.font()), familyName: "")
        XCTAssertGreaterThanOrEqual(metrics.lineSpacing, 0)
        XCTAssertTrue(metrics.lineGap.isFinite && metrics.underlineThickness.isFinite && metrics.underlinePosition.isFinite)
    }
}

// MARK: - 拼字体

private func be16(_ values: Int...) -> [UInt8] { values.flatMap { [UInt8($0 >> 8 & 255), UInt8($0 & 255)] } }
private func be32(_ values: Int...) -> [UInt8] { values.flatMap { be16($0 >> 16 & 0xFFFF, $0 & 0xFFFF) } }
private func coverage(_ glyphs: [Int]) -> [UInt8] { be16(1, glyphs.count) + glyphs.flatMap { be16($0) } }

private func lookup(_ type: Int, _ subtables: [[UInt8]]) -> [UInt8] {
    var offsets: [UInt8] = [], end = 6 + subtables.count * 2
    for subtable in subtables {
        offsets += be16(end)
        end += subtable.count
    }
    return be16(type, 0, subtables.count) + offsets + subtables.flatMap { $0 }
}

/// 只有一个特性（liga，不分文种）的 GSUB
private func layoutTable(_ lookups: [[UInt8]]) -> [UInt8] {
    let script = be16(1) + Array("DFLT".utf8) + be16(8, 4, 0, 0, 0xFFFF, 1, 0)
    let features = be16(1) + Array("liga".utf8) + be16(8, 0, lookups.count) + lookups.indices.flatMap { be16($0) }
    var offsets: [UInt8] = [], end = 2 + lookups.count * 2
    for lookup in lookups {
        offsets += be16(end)
        end += lookup.count
    }
    return be16(1, 0, 10, 10 + script.count, 10 + script.count + features.count) + script + features + be16(lookups.count) + offsets + lookups.flatMap { $0 }
}

/// 拆成一张张表的字体文件，换掉几张再拼回去
private struct FontFile {
    private let version: [UInt8]
    private var tables: [String: [UInt8]] = [:]

    init(_ url: URL) throws {
        let bytes = [UInt8](try Data(contentsOf: url))
        func u32(_ i: Int) -> Int { bytes[i..<(i + 4)].reduce(0) { $0 << 8 | Int($1) } }
        version = Array(bytes.prefix(4))
        for record in (0..<Int(bytes[5])).map({ 12 + $0 * 16 }) {
            tables[String(decoding: bytes[record..<(record + 4)], as: UTF8.self)] = Array(bytes[u32(record + 8)..<(u32(record + 8) + u32(record + 12))])
        }
    }

    subscript(tag: String) -> [UInt8]? {
        get { tables[tag] }
        set { tables[tag] = newValue }
    }

    func font() -> CTFont? {
        var header = version + be16(tables.count, 0, 0, 0), body: [UInt8] = []
        for (tag, data) in tables.sorted(by: { $0.key < $1.key }) {
            header += Array(tag.utf8) + be32(0, 12 + tables.count * 16 + body.count, data.count)
            body += data + [UInt8](repeating: 0, count: (4 - data.count % 4) % 4)
        }
        return CTFontManagerCreateFontDescriptorFromData(Data(header + body) as CFData).map { CTFontCreateWithFontDescriptor($0, 44, nil) }
    }
}
