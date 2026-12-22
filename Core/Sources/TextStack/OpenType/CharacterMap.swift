import Foundation

/// cmap：码位 → 字形。不用 CoreText 的 CTFontGetGlyphsForCharacters：它会给缺的字凑字形，
/// 而 Blink 只认字体里真有的，缺了就去下一个字体找。
final class CharacterMap {
    private let subtable: FontData
    private let encoding: Encoding
    private let variationSelectors: FontData

    private enum Encoding { case unicode, symbol, macRoman, ascii }

    /// 256 个码位一页，用到才填
    private var pages: [UnsafeMutablePointer<UInt16>?]
    private static let pageCount = 0x110000 >> 8

    init(_ cmap: FontData) {
        var tables: [Int: FontData] = [:]
        for i in 0..<cmap.u16(2) {
            let record = 4 + i * 8
            tables[cmap.u16(record) << 16 | cmap.u16(record + 2)] = cmap.table32(record + 4)
        }
        func table(_ platform: Int, _ encoding: Int) -> FontData? {
            guard let table = tables[platform << 16 | encoding], !table.isEmpty else { return nil }
            return table
        }
        // 符号字体优先认 (3,0)，其余先要能覆盖增补平面的
        let unicodeOrder = [(3, 10), (0, 6), (0, 4), (3, 1), (0, 3), (0, 2), (0, 1), (0, 0)]
        if let symbol = table(3, 0) {
            subtable = symbol
            encoding = .symbol
        } else if let unicode = unicodeOrder.lazy.compactMap({ table($0.0, $0.1) }).first {
            subtable = unicode
            encoding = .unicode
        } else if let roman = table(1, 0) {
            subtable = roman
            encoding = .macRoman
        } else if let mac = tables.first(where: { $0.key >> 16 == 1 })?.value {
            subtable = mac
            encoding = .ascii
        } else {
            subtable = .empty
            encoding = .unicode
        }
        let selectors = table(0, 5) ?? .empty
        variationSelectors = selectors.u16(0) == 14 ? selectors : .empty
        pages = Array(repeating: nil, count: CharacterMap.pageCount)
    }

    deinit { for page in pages { page?.deallocate() } }

    /// 没有这个字返回 0
    @inline(__always) func glyph(_ character: UInt32) -> UInt32 {
        guard character < 0x110000 else { return 0 }
        if let page = pages[Int(character >> 8)] { return UInt32(page[Int(character & 0xFF)]) }
        return UInt32(fillPage(character >> 8)[Int(character & 0xFF)])
    }

    private func fillPage(_ index: UInt32) -> UnsafeMutablePointer<UInt16> {
        let page = UnsafeMutablePointer<UInt16>.allocate(capacity: 256)
        for i in 0..<256 { page[i] = UInt16(truncatingIfNeeded: encodedGlyph(Int(index) << 8 | i)) }
        pages[Int(index)] = page
        return page
    }

    private func encodedGlyph(_ character: Int) -> Int {
        switch encoding {
        case .unicode:
            return lookUp(character)
        case .symbol:
            let direct = lookUp(character)
            return direct != 0 || character > 0xFF ? direct : lookUp(0xF000 + character)
        case .ascii:
            return character < 0x80 ? lookUp(character) : 0
        case .macRoman:
            if character < 0x80 { return lookUp(character) }
            guard let scalar = Unicode.Scalar(UInt32(character)),
                  let bytes = String(Character(scalar)).data(using: .macOSRoman), bytes.count == 1 else { return 0 }
            return lookUp(Int(bytes[0]))
        }
    }

    private func lookUp(_ character: Int) -> Int {
        switch subtable.u16(0) {
        case 0:
            return character < 256 ? subtable.u8(6 + character) : 0
        case 4:
            return lookUpSegments(character)
        case 6:
            let index = character - subtable.u16(6)
            return index >= 0 && index < subtable.u16(8) ? subtable.u16(10 + index * 2) : 0
        case 10:
            let index = character - subtable.u32(12)
            return index >= 0 && index < subtable.u32(16) ? subtable.u16(20 + index * 2) : 0
        case 12, 13:
            var low = 0, high = subtable.u32(12) - 1
            while low <= high {
                let middle = (low + high) >> 1, group = 16 + middle * 12
                if character < subtable.u32(group) {
                    high = middle - 1
                } else if character > subtable.u32(group + 4) {
                    low = middle + 1
                } else {
                    let offset = subtable.u16(0) == 12 ? character - subtable.u32(group) : 0
                    return (subtable.u32(group + 8) + offset) & 0xFFFF
                }
            }
            return 0
        default:
            return 0
        }
    }

    private func lookUpSegments(_ character: Int) -> Int {
        guard character <= 0xFFFF else { return 0 }
        let segmentCount = subtable.u16(6) / 2
        let ends = 14, starts = 16 + segmentCount * 2, deltas = starts + segmentCount * 2, ranges = deltas + segmentCount * 2
        var low = 0, high = segmentCount - 1
        while low <= high {
            let i = (low + high) >> 1
            if character > subtable.u16(ends + i * 2) {
                low = i + 1
            } else if character < subtable.u16(starts + i * 2) {
                high = i - 1
            } else {
                let rangeOffset = subtable.u16(ranges + i * 2)
                if rangeOffset == 0 { return (character + subtable.u16(deltas + i * 2)) & 0xFFFF }
                let index = rangeOffset / 2 + (character - subtable.u16(starts + i * 2)) + i - segmentCount
                let glyph = index >= 0 ? subtable.u16(ranges + segmentCount * 2 + index * 2) : 0
                return glyph == 0 ? 0 : (glyph + subtable.u16(deltas + i * 2)) & 0xFFFF
            }
        }
        return 0
    }

    /// 字体自己登记过的"字 + 变体选择符"
    func variationGlyph(_ character: UInt32, selector: UInt32) -> UInt32? {
        var low = 0, high = variationSelectors.u32(6) - 1
        while low <= high {
            let middle = (low + high) >> 1, record = 10 + middle * 11
            let candidate = variationSelectors.u32(record) >> 8
            if selector < candidate {
                high = middle - 1
            } else if selector > candidate {
                low = middle + 1
            } else {
                if usesDefaultGlyph(variationSelectors.table32(record + 3), Int(character)) {
                    let glyph = glyph(character)
                    return glyph == 0 ? nil : glyph
                }
                return ownGlyph(variationSelectors.table32(record + 7), Int(character))
            }
        }
        return nil
    }

    private func usesDefaultGlyph(_ ranges: FontData, _ character: Int) -> Bool {
        var low = 0, high = ranges.u32(0) - 1
        while low <= high {
            let middle = (low + high) >> 1, packed = ranges.u32(4 + middle * 4)
            let start = packed >> 8
            if character < start { high = middle - 1 } else if character > start + (packed & 0xFF) { low = middle + 1 } else { return true }
        }
        return false
    }

    private func ownGlyph(_ mappings: FontData, _ character: Int) -> UInt32? {
        var low = 0, high = mappings.u32(0) - 1
        while low <= high {
            let middle = (low + high) >> 1, record = 4 + middle * 5
            let candidate = mappings.u32(record) >> 8
            if character < candidate {
                high = middle - 1
            } else if character > candidate {
                low = middle + 1
            } else {
                let glyph = mappings.u16(record + 3)
                return glyph == 0 ? nil : UInt32(glyph)
            }
        }
        return nil
    }
}
