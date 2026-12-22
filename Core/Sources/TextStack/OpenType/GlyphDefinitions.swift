/// GDEF：字形类别（基字 / 连字 / 记号）、记号的附着类与过滤集
final class GlyphDefinitions {
    private let classes: FontData
    private let markAttachClasses: FontData
    private let markSets: FontData
    let variationStore: VariationStore

    let hasGlyphClasses: Bool

    init(gdef: FontData, gsubLength: Int, gposLength: Int) {
        let isBlocked = GlyphDefinitions.brokenTables.contains([gdef.count, gsubLength, gposLength])
        let table = isBlocked ? .empty : gdef
        let minor = table.u16(2)
        classes = table.table16(4)
        markAttachClasses = table.table16(10)
        markSets = minor >= 2 ? table.table16(12) : .empty
        variationStore = minor >= 3 ? VariationStore(table.table32(14)) : .none
        hasGlyphClasses = !classes.isEmpty
    }

    func properties(of glyph: UInt32) -> UInt16 {
        switch glyphClass(classes, glyph) {
        case 1: return GlyphBits.base
        case 2: return GlyphBits.ligature
        case 3: return GlyphBits.mark | UInt16(truncatingIfNeeded: glyphClass(markAttachClasses, glyph) << 8)
        default: return 0
        }
    }

    func isMark(_ glyph: UInt32) -> Bool { hasGlyphClasses && glyphClass(classes, glyph) == 3 }

    var markSetCount: Int { markSets.u16(0) == 1 ? markSets.u16(2) : 0 }

    func markSet(_ index: Int, contains glyph: UInt32) -> Bool {
        index < markSetCount && coverageIndex(markSets.table32(4 + index * 4), glyph) >= 0
    }

    /// 这几份字体（Times New Roman、Tahoma、Courier New…）的 GDEF 把会占宽度的字标成了记号，
    /// 只能按三张表的长度认出来、整张不用。清单照抄 HarfBuzz
    private static let brokenTables: Set<[Int]> = [
        [442, 2874, 42038], [430, 2874, 40662], [442, 2874, 39116], [430, 2874, 39374], [490, 3046, 41638],
        [478, 3046, 41902], [898, 12554, 46470], [910, 12566, 47732], [928, 23298, 59332], [940, 23310, 60732],
        [964, 23836, 60072], [976, 23832, 61456], [994, 24474, 60336], [1006, 24470, 61740], [1006, 24576, 61346],
        [1018, 24572, 62828], [1006, 24576, 61352], [1018, 24572, 62834], [832, 7324, 47162], [844, 7302, 45474],
        [180, 13054, 7254], [192, 12638, 7254], [192, 12690, 7254], [188, 248, 3852], [188, 264, 3426],
        [1058, 47032, 11818], [1046, 47030, 12600], [1058, 71796, 16770], [1046, 71790, 17862], [1046, 71788, 17112],
        [1058, 71794, 17514], [1330, 109904, 57938], [1330, 109904, 58972], [1004, 59092, 14836], [588, 5078, 14418],
        [588, 5078, 14238], [894, 17162, 33960], [894, 17154, 34472], [816, 7868, 17052], [816, 7868, 17138]
    ]
}
