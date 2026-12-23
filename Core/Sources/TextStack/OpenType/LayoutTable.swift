/// 查找表里的一张子表，扩展子表（type 7 / 9）已经展开
struct LookupSubtable {
    let type: Int
    let format: Int
    let data: FontData
    /// 第一个字形的粗略集合
    let digest: GlyphDigest
}

final class LayoutLookup {
    /// 低 16 位是 LookupFlag，用记号过滤集时高 16 位是集合编号
    let properties: Int
    let subtables: [LookupSubtable]
    let digest: GlyphDigest
    let isReverse: Bool

    init(_ data: FontData, isSubstitution: Bool, markSetCount: Int, entriesLeft: inout Int) {
        let type = data.u16(0), flag = data.u16(2), count = data.u16(4)
        var properties = flag
        if flag & LookupFlag.useMarkFilteringSet != 0 {
            let set = data.u16(6 + count * 2)
            properties = set < markSetCount ? flag | set << 16 : flag & ~LookupFlag.useMarkFilteringSet
        }
        self.properties = properties
        var subtables: [LookupSubtable] = []
        var digest = GlyphDigest()
        let extensionType = isSubstitution ? 7 : 9
        for i in 0..<count {
            var subtable = data.table16(6 + i * 2)
            var subtableType = type
            if type == extensionType {
                subtableType = subtable.u16(2)
                subtable = subtable.table32(4)
            }
            guard !subtable.isEmpty else { continue }
            let format = subtable.u16(0)
            let isContext = subtableType == (isSubstitution ? 5 : 7), isChain = subtableType == (isSubstitution ? 6 : 8)
            let coverage: FontData
            if format == 3, isContext {
                coverage = subtable.table16(6)
            } else if format == 3, isChain {
                coverage = subtable.table16(6 + subtable.u16(2) * 2)
            } else {
                coverage = subtable.table16(2)
            }
            entriesLeft -= 1 + coverageCount(coverage)
            guard entriesLeft > 0 else { break }
            var subtableDigest = GlyphDigest()
            subtableDigest.insert(coverage: coverage)
            digest.formUnion(subtableDigest)
            subtables.append(LookupSubtable(type: subtableType, format: format, data: subtable, digest: subtableDigest))
        }
        // 扩展子表的类型必须一致：反向的和普通的混在一起会原地打转。HarfBuzz 也是整张不要
        if subtables.contains(where: { $0.type != subtables[0].type }) { subtables = [] }
        self.subtables = subtables
        self.digest = digest
        isReverse = isSubstitution && (subtables.first?.type ?? type) == 8
    }
}

enum LookupFlag {
    static let rightToLeft = 0x01
    static let ignoreBaseGlyphs = 0x02
    static let ignoreLigatures = 0x04
    static let ignoreMarks = 0x08
    static let ignoreFlags = 0x0E
    static let useMarkFilteringSet = 0x10
    static let markAttachmentType = 0xFF00
}

/// GSUB 或 GPOS 的表头：文种 / 语言 / 特性 / 查找表
final class LayoutTable {
    let isSubstitution: Bool
    let length: Int
    private let data: FontData
    private let scripts: FontData, features: FontData, lookupList: FontData, featureVariations: FontData
    private let markSetCount: Int
    private var lookups: [LayoutLookup?]
    /// 覆盖表还能看多少条。坏字体的几万张子表可以指着同一张几万条的覆盖表，看完要几分钟；正常字体远远用不完
    private var entriesLeft: Int

    init(_ data: FontData, isSubstitution: Bool, markSetCount: Int) {
        self.isSubstitution = isSubstitution
        self.data = data
        self.markSetCount = markSetCount
        length = data.count
        let isUsable = data.u16(0) == 1
        scripts = isUsable ? data.table16(4) : .empty
        features = isUsable ? data.table16(6) : .empty
        lookupList = isUsable ? data.table16(8) : .empty
        featureVariations = isUsable && data.u16(2) >= 1 ? data.table32(10) : .empty
        lookups = Array(repeating: nil, count: lookupList.u16(0))
        entriesLeft = max(data.count * 64, 16384)
    }

    var hasData: Bool { !lookupList.isEmpty || !features.isEmpty || !scripts.isEmpty }
    var lookupCount: Int { lookups.count }

    func lookup(_ index: Int) -> LayoutLookup? {
        guard index < lookups.count else { return nil }
        if let lookup = lookups[index] { return lookup }
        let lookup = LayoutLookup(lookupList.table16(2 + index * 2), isSubstitution: isSubstitution, markSetCount: markSetCount, entriesLeft: &entriesLeft)
        lookups[index] = lookup
        return lookup
    }

    // MARK: 文种与语言

    struct ScriptChoice {
        var table: FontData = .empty
        var tag: UInt32 = 0
        /// 只有真正按文种标签找到才算；落到 DFLT / latn 不算
        var isExactMatch = false
    }

    private func script(_ wanted: UInt32) -> FontData? {
        for i in 0..<scripts.u16(0) where UInt32(scripts.u32(2 + i * 6)) == wanted { return scripts.table16(6 + i * 6) }
        return nil
    }

    func selectScript(_ tags: [UInt32]) -> ScriptChoice {
        for wanted in tags {
            if let table = script(wanted) { return ScriptChoice(table: table, tag: wanted, isExactMatch: true) }
        }
        for fallback in [tag("DFLT"), tag("dflt"), tag("latn")] {
            if let table = script(fallback) { return ScriptChoice(table: table, tag: fallback, isExactMatch: false) }
        }
        return ScriptChoice()
    }

    func selectLanguage(_ tags: [UInt32], in script: FontData) -> FontData {
        for wanted in tags + [tag("dflt")] {
            for i in 0..<script.u16(2) where UInt32(script.u32(4 + i * 6)) == wanted { return script.table16(8 + i * 6) }
        }
        return script.table16(0)
    }

    // MARK: 特性

    func requiredFeature(of language: FontData) -> (index: Int, tag: UInt32)? {
        let index = language.isEmpty ? 0xFFFF : language.u16(2)
        return index == 0xFFFF ? nil : (index, featureTag(index))
    }

    func feature(_ wanted: UInt32, in language: FontData) -> Int? {
        for i in 0..<language.u16(4) {
            let index = language.u16(6 + i * 2)
            if featureTag(index) == wanted { return index }
        }
        return nil
    }

    /// 不管哪个文种，表里有没有登记过这个特性
    func hasFeature(_ wanted: UInt32) -> Bool { (0..<features.u16(0)).contains { featureTag($0) == wanted } }

    private func featureTag(_ index: Int) -> UInt32 {
        index < features.u16(0) ? UInt32(features.u32(2 + index * 6)) : 0
    }

    /// 可变字体可以按坐标换掉某些特性的查找表列表；返回命中的那条记录
    func featureVariation(for coordinates: [Int]) -> FontData? {
        guard !featureVariations.isEmpty else { return nil }
        for i in 0..<featureVariations.u32(4) {
            let conditions = featureVariations.table32(8 + i * 8)
            let matches = (0..<conditions.u16(0)).allSatisfy { j in
                let condition = conditions.table32(2 + j * 4)
                guard condition.u16(0) == 1 else { return false }
                let axis = condition.u16(2)
                let coordinate = axis < coordinates.count ? coordinates[axis] : 0
                return condition.i16(4) <= coordinate && coordinate <= condition.i16(6)
            }
            if matches { return featureVariations.table32(12 + i * 8) }
        }
        return nil
    }

    func lookupIndices(ofFeature index: Int, variation: FontData?) -> [Int] {
        var feature = features.table16(6 + index * 6)
        if let variation {
            for i in 0..<variation.u16(4) where variation.u16(6 + i * 6) == index { feature = variation.table32(8 + i * 6) }
        }
        return (0..<feature.u16(2)).map { feature.u16(4 + $0 * 2) }
    }
}
