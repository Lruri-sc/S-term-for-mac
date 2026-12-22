/// canvas 量字宽时的切词规则（对应 Blink 的 plain_text_node.cc）：空格单独算，中日韩字一个一个算
enum WordSegmenter {
    /// `range` 里的各个词；从右到左的一段按画出来的先后排
    static func words(in text: [UInt16], _ range: Range<Int>, isRightToLeft: Bool) -> [Range<Int>] {
        var words: [Range<Int>] = []
        var start = range.lowerBound
        while start < range.upperBound {
            let end = wordEnd(text, start, limit: range.upperBound)
            words.append(start..<end)
            start = end
        }
        return isRightToLeft ? words.reversed() : words
    }

    private static func isDelimiter(_ character: UInt32) -> Bool { character == 0x20 || character == 0x09 || character == 0x200B }

    private static func wordEnd(_ text: [UInt16], _ start: Int, limit: Int) -> Int {
        guard start + 1 < limit, !isDelimiter(UInt32(text[start])) else { return start + 1 }
        func character(at i: inout Int) -> UInt32 {
            let character = text.codePoint(at: i)
            // 代理对可能被范围切开
            guard character > 0xFFFF, i + 2 <= limit else { i += 1; return UInt32(text[i - 1]) }
            i += 2
            return character
        }
        var end = start
        let first = character(at: &end)
        guard isIdeographOrSymbol(first) else {
            while end < limit {
                var next = end
                let c = character(at: &next)
                if isDelimiter(c) || isIdeographOrSymbol(c) && !attaches(c) { return end }
                end = next
            }
            return limit
        }
        // 记号、变体选择符、表情零件都粘在前一个字上；没有文种的符号还能粘一个有文种的字
        var hasScript = !CharacterRules.isCommonOrInherited(first)
        while end < limit {
            var next = end
            let c = character(at: &next)
            let sticks: Bool
            if attaches(c) || c == 0x200D || ICU.has(UnicodeProperty.emojiComponent, c) || CharacterTraits.isExtendedPictographic(c) {
                sticks = true
            } else if isIdeographOrSymbol(c), CharacterRules.isCommonOrInherited(c) {
                sticks = true
            } else if isIdeographOrSymbol(c), !hasScript {
                hasScript = true
                sticks = true
            } else {
                sticks = false
            }
            if !sticks { return end }
            end = next
        }
        return limit
    }

    /// 组合记号、修饰字母、修饰符号
    private static func attaches(_ character: UInt32) -> Bool {
        let category = CharacterTraits.category(character)
        return GeneralCategory.isMark(category) || category == GeneralCategory.modifierLetter || category == GeneralCategory.modifierSymbol
    }

    // MARK: 中日韩字和符号

    static func isIdeographOrSymbol(_ character: UInt32) -> Bool { character >= 0x2C7 && table[character] }

    private static let table = PagedTable<Bool> { character in
        singles.contains(character) || ICU.has(UnicodeProperty.emojiPresentation, character)
            || stride(from: 0, to: ranges.count, by: 2).contains { ranges[$0] <= character && character <= ranges[$0 + 1] }
    }

    // 以下两张表来自 Chromium 的 character_property_data.h（Copyright The Chromium Authors，BSD 许可）。
    // 第一张表最后一行是能组成表情序列、但默认不显示成彩色的字符
    private static let singles: Set<UInt32> = [
        0x2C7, 0x2CA, 0x2CB, 0x2D9, 0x2020, 0x2021, 0x2030, 0x203B, 0x203C, 0x2042, 0x2047, 0x2048, 0x2049, 0x2051, 0x20DD, 0x20DE, 0x2100,
        0x2103, 0x2105, 0x2109, 0x210A, 0x2113, 0x2116, 0x2121, 0x212B, 0x213B, 0x2150, 0x2151, 0x2152, 0x217F, 0x2189, 0x2307, 0x2312, 0x23CE,
        0x2423, 0x25A0, 0x25A1, 0x25A2, 0x25AA, 0x25AB, 0x25B1, 0x25B2, 0x25B3, 0x25B6, 0x25B7, 0x25BC, 0x25BD, 0x25C0, 0x25C1, 0x25C6, 0x25C7,
        0x25C9, 0x25CB, 0x25CC, 0x25EF, 0x2605, 0x2606, 0x260E, 0x2616, 0x2617, 0x26A0, 0x2713, 0x271A, 0x273F, 0x2740, 0x2756, 0x2763, 0x2B1A,
        0xFE10, 0xFE11, 0xFE12, 0xFE19, 0xFF1D, 0x1F100, 0x1F200, 0x1F237, 0x1F32C, 0x1F336, 0x1F37D, 0x1F43F, 0x1F54F, 0x1F93B, 0x1F946,
        0x2194, 0x2195, 0x261D, 0x2620, 0x2640, 0x2642, 0x2695, 0x2696, 0x26A7, 0x26D3, 0x26F9, 0x2708, 0x270C, 0x270D, 0x2744, 0x2764, 0x27A1,
        0x1F32B, 0x1F3CB, 0x1F3CC, 0x1F3F3, 0x1F441, 0x1F574, 0x1F575, 0x1F590, 0x1F5E8
    ]

    /// 两个一对，含两端
    private static let ranges: [UInt32] = [
        0x2E80, 0x2FDF, 0x31C0, 0x31EF, 0x3400, 0x4DBF, 0x4E00, 0x9FFF, 0xF900, 0xFAFF, 0x20000, 0x2FFFF, 0x2156, 0x215A, 0x2160, 0x216B,
        0x2170, 0x217B, 0x23BE, 0x23CC, 0x2460, 0x2492, 0x249C, 0x24FF, 0x25CE, 0x25D3, 0x25E2, 0x25E6, 0x2600, 0x2603, 0x2660, 0x266F,
        0x2672, 0x267D, 0x2776, 0x277F, 0x2FF0, 0x302D, 0x3031, 0x312F, 0x3190, 0x31BF, 0x3200, 0x33FF, 0x4DC0, 0x4DFF, 0xF860, 0xF862,
        0xFE30, 0xFE6F, 0xFF00, 0xFF0C, 0xFF0E, 0xFF1A, 0xFF1F, 0xFFEF, 0x16FE0, 0x16FFF, 0x17000, 0x187FF, 0x18800, 0x18AFF, 0x1B000, 0x1B0FF,
        0x1B100, 0x1B12F, 0x1B170, 0x1B2FF, 0x1F110, 0x1F129, 0x1F130, 0x1F149, 0x1F150, 0x1F169, 0x1F170, 0x1F189, 0x1F202, 0x1F219,
        0x1F21B, 0x1F22E, 0x1F230, 0x1F231, 0x1F23B, 0x1F24F, 0x1F252, 0x1F2FF, 0x1F321, 0x1F32A, 0x1F394, 0x1F39F, 0x1F3CD, 0x1F3CE,
        0x1F3D4, 0x1F3DF, 0x1F3F1, 0x1F3F2, 0x1F3F5, 0x1F3F7, 0x1F4FD, 0x1F4FE, 0x1F53E, 0x1F54A, 0x1F568, 0x1F573, 0x1F576, 0x1F579,
        0x1F57B, 0x1F58F, 0x1F591, 0x1F594, 0x1F597, 0x1F5A3, 0x1F5A5, 0x1F5E7, 0x1F5E9, 0x1F5FA, 0x1F650, 0x1F67F, 0x1F6C6, 0x1F6CB,
        0x1F6CD, 0x1F6CF, 0x1F6D3, 0x1F6D4, 0x1F6D9, 0x1F6DB, 0x1F6E0, 0x1F6EA, 0x1F6ED, 0x1F6F3, 0x1F6FD, 0x1F6FF, 0x1F900, 0x1F90B,
        0x1FAC9, 0x1FACC
    ]
}
