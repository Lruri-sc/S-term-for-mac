/// 整形要用的每个码位的基本属性。ICU 查一次要几十纳秒，一屏字要查好几遍，所以按页缓存。
enum CharacterTraits {
    private static let pages = PagedTable<UInt16>(compute: computeProperties)
    private static let kinds = PagedTable<UInt8>(compute: computeKind)

    /// 布局见 `UnicodeBits`；组合记号的高 8 位是修正过的组合类
    @inline(__always) static func properties(_ character: UInt32) -> UInt16 { pages[character] }

    @inline(__always) static func category(_ character: UInt32) -> UInt8 { UInt8(pages[character] & UnicodeBits.category) }

    /// 单独成簇、整形时没有任何特殊待遇的字符：可以走"查 cmap + 取前进量"的捷径
    @inline(__always) static func isPlain(_ character: UInt32) -> Bool { kinds[character] & 1 != 0 }

    /// 字体没有这个字时，还能拆开或用别的字顶替
    @inline(__always) static func hasSubstitute(_ character: UInt32) -> Bool { kinds[character] & 2 != 0 }

    static func isRegionalIndicator(_ character: UInt32) -> Bool { (0x1F1E6...0x1F1FF).contains(character) }

    static func isVariationSelector(_ character: UInt32) -> Bool {
        (0xFE00...0xFE0F).contains(character) || (0xE0100...0xE01EF).contains(character)
    }

    static func isExtendedPictographic(_ character: UInt32) -> Bool { ICU.has(UnicodeProperty.extendedPictographic, character) }

    private static func computeProperties(_ character: UInt32) -> UInt16 {
        let category = ICU.category(character)
        var properties = UInt16(category)
        guard character >= 0x80 else { return properties }
        if isDefaultIgnorable(character) {
            properties |= UnicodeBits.ignorable
            switch character {
            case 0x200C: properties |= UnicodeBits.zwnj
            case 0x200D: properties |= UnicodeBits.zwj
            // 画出来要隐藏，但参与替换规则匹配
            case 0x180B...0x180D, 0x180F, 0xE0020...0xE007F, 0x034F: properties |= UnicodeBits.hidden
            default: break
            }
        }
        if GeneralCategory.isMark(category) { properties |= UnicodeBits.continuation | UInt16(combiningClass(character)) << 8 }
        return properties
    }

    private static func computeKind(_ character: UInt32) -> UInt8 {
        let properties = computeProperties(character)
        let special = UnicodeBits.ignorable | UnicodeBits.hidden | UnicodeBits.continuation
        let isPlain: Bool
        switch character {
        // 接在前一个字后面的、要成对的、会触发自动分数的
        case 0xFF9E, 0xFF9F, 0x1F3FB...0x1F3FF, 0x1F1E6...0x1F1FF, 0x2044: isPlain = false
        default: isPlain = properties & special == 0
        }
        let hasSubstitute = UInt8(properties & UnicodeBits.category) == GeneralCategory.spaceSeparator || character == 0x2011 || ICU.decompose(character) != nil
        return (isPlain ? 1 : 0) | (hasSubstitute ? 2 : 0)
    }

    /// HarfBuzz 自己的清单，比 Unicode 属性少几个（例如谚文填充符要占位，不能隐藏）
    private static func isDefaultIgnorable(_ character: UInt32) -> Bool {
        switch character {
        case 0x00AD, 0x034F, 0x061C, 0x17B4...0x17B5, 0x180B...0x180E, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x206F,
             0xFE00...0xFE0F, 0xFEFF, 0xFFF0...0xFFF8, 0x1D173...0x1D17A, 0xE0000...0xE0FFF: return true
        default: return false
        }
    }

    // MARK: 组合类

    /// 希伯来、阿拉伯、泰卢固、泰、藏文的组合类按"实际该怎么排"重新编号
    static let modifiedClasses: [UInt8: UInt8] = [
        10: 22, 11: 15, 12: 16, 13: 17, 14: 23, 15: 18, 16: 19, 17: 20, 18: 21, 19: 14, 20: 24, 21: 12, 22: 25, 23: 13, 24: 10, 25: 11,
        27: 28, 28: 29, 29: 30, 30: 31, 31: 32, 32: 33, 33: 27, 84: 4, 91: 5, 103: 3, 130: 132, 132: 131
    ]

    private static func combiningClass(_ character: UInt32) -> UInt8 {
        switch character {
        case 0x1A60, 0x0FC6: return 254
        case 0x0F39: return 127
        default:
            let standard = ICU.combiningClass(character)
            return modifiedClasses[standard] ?? standard
        }
    }
}

/// 按码位查的表，256 个一页，用到才算
final class PagedTable<Value> {
    private var pages: [UnsafeMutablePointer<Value>?] = Array(repeating: nil, count: 0x110000 >> 8)
    private let compute: (UInt32) -> Value

    init(compute: @escaping (UInt32) -> Value) { self.compute = compute }

    deinit { for page in pages { page?.deallocate() } }

    @inline(__always) subscript(_ character: UInt32) -> Value {
        let character = character < 0x110000 ? character : 0xFFFD
        if let page = pages[Int(character >> 8)] { return page[Int(character & 0xFF)] }
        return fill(character >> 8)[Int(character & 0xFF)]
    }

    private func fill(_ index: UInt32) -> UnsafeMutablePointer<Value> {
        let page = UnsafeMutablePointer<Value>.allocate(capacity: 256)
        for i in 0..<256 { (page + i).initialize(to: compute(index << 8 | UInt32(i))) }
        pages[Int(index)] = page
        return page
    }
}
