import CoreText
import Foundation

/// 一个字体面的数据，和字号无关：各张表、字符映射、编译好的整形方案。
final class FontProgram {
    /// 表数据的持有者；`FontData` 都指向这里
    private let storage: [CFData]

    let unitsPerEm: Int
    let characterMap: CharacterMap
    let definitions: GlyphDefinitions
    let substitution: LayoutTable
    let positioning: LayoutTable
    let metamorphosis: GlyphMetamorphosis?
    let extendedKerning: AppleKerning?
    let kerning: AppleKerning?
    let tracking: Tracking?
    let hasColorTable: Bool
    /// 有 trak 没有 sbix 的字体（苹方、系统字体），Blink 改用字体文件里的前进量，不问 CoreText
    let usesFileAdvances: Bool

    private let horizontalMetrics: FontData
    private let longMetricCount: Int
    private let glyphCount: Int
    private let advanceVariations: FontData
    private let fvar: FontData
    private let avar: FontData

    /// 可变字体换了坐标，开哪些查找表可能跟着变
    private struct PlanSlot: Hashable {
        let key: ShapePlan.Key
        let coordinates: [Int]
    }
    private var plans: [PlanSlot: ShapePlan] = [:]
    private var recentPlan: (slot: PlanSlot, plan: ShapePlan)?

    init(_ font: CTFont) {
        var storage: [CFData] = []
        func load(_ name: StaticString) -> FontData {
            guard let data = CTFontCopyTable(font, CTFontTableTag(tag(name)), []), let base = CFDataGetBytePtr(data) else { return .empty }
            storage.append(data)
            return FontData(base: base, count: CFDataGetLength(data))
        }
        let upem = load("head").u16(18)
        unitsPerEm = (16...16384).contains(upem) ? upem : 1000
        characterMap = CharacterMap(load("cmap"))
        let gsub = load("GSUB"), gpos = load("GPOS")
        definitions = GlyphDefinitions(gdef: load("GDEF"), gsubLength: gsub.count, gposLength: gpos.count)
        substitution = LayoutTable(gsub, isSubstitution: true, markSetCount: definitions.markSetCount)
        positioning = LayoutTable(gpos, isSubstitution: false, markSetCount: definitions.markSetCount)
        glyphCount = load("maxp").u16(4)
        metamorphosis = GlyphMetamorphosis(morx: load("morx"), features: load("feat"), glyphCount: glyphCount)
        extendedKerning = AppleKerning(kerx: load("kerx"), anchors: load("ankr"), glyphCount: glyphCount)
        kerning = AppleKerning(kern: load("kern"), glyphCount: glyphCount)
        let trak = load("trak"), stat = load("STAT"), sbix = load("sbix")
        tracking = trak.u32(0) != 0 && stat.u32(0) != 0 ? Tracking(trak) : nil
        usesFileAdvances = !trak.isEmpty && sbix.isEmpty
        hasColorTable = !sbix.isEmpty || !load("COLR").isEmpty && !load("CPAL").isEmpty || !load("CBDT").isEmpty && !load("CBLC").isEmpty
        horizontalMetrics = load("hmtx")
        longMetricCount = load("hhea").u16(34)
        advanceVariations = load("HVAR")
        fvar = load("fvar")
        avar = load("avar")
        self.storage = storage
    }

    /// 字体当前各轴的取值，换成 2.14 定点的规范化坐标；不是可变字体就是空
    func coordinates(of font: CTFont) -> [Int] {
        guard !fvar.isEmpty else { return [] }
        var values: [UInt32: Double] = [:]
        for (axis, value) in CTFontCopyVariation(font) as? [NSNumber: NSNumber] ?? [:] { values[axis.uint32Value] = value.doubleValue }
        return VariationCoordinates.normalized(axes: values, fvar: fvar, avar: avar)
    }

    /// 字体文件里写的前进量（字体单位）
    func fileAdvance(_ glyph: UInt32, coordinates: [Int]) -> Int {
        guard !horizontalMetrics.isEmpty, longMetricCount > 0 else { return unitsPerEm / 2 }
        guard Int(glyph) < glyphCount else { return 0 }
        let advance = horizontalMetrics.u16(min(Int(glyph), longMetricCount - 1) * 4)
        guard !advanceVariations.isEmpty, coordinates.contains(where: { $0 != 0 }) else { return advance }
        let map = advanceVariations.table32(8)
        let entry = map.isEmpty ? (outer: 0, inner: Int(glyph)) : VariationIndexMap(data: map).index(of: Int(glyph))
        let delta = VariationStore(advanceVariations.table32(4)).delta(outer: entry.outer, inner: entry.inner, coordinates: coordinates)
        return Int(max(0, Float(advance) + delta.rounded()))
    }

    func plan(_ key: ShapePlan.Key, coordinates: [Int]) -> ShapePlan {
        let slot = PlanSlot(key: key, coordinates: coordinates)
        // 一款字体多半连着用在同一种文字上，记住上一次的就不用算散列
        if let recentPlan, recentPlan.slot == slot { return recentPlan.plan }
        let plan = plans[slot] ?? ShapePlan(key, program: self, coordinates: coordinates)
        plans[slot] = plan
        recentPlan = (slot, plan)
        return plan
    }
}

/// 某个字号下用来整形的字体。坐标和前进量都是 16.16 定点（HarfBuzz 的单位），1 = 1/65536 像素。
final class ShapingFont {
    let program: FontProgram
    let ctFont: CTFont
    let size: Double
    /// CSS 里写的字号（不乘缩放比）；字距表（trak）按它查
    let specifiedSize: Double
    let coordinates: [Int]
    let hasNonZeroCoordinates: Bool

    let scale: Int32
    private let multiplier: Int64
    private let floatMultiplier: Float

    private let ink: GlyphInk
    private var advancePages: [UnsafeMutablePointer<Int32>?] = Array(repeating: nil, count: 256)
    private var synthesizedGlyphs: [UInt32: UInt32] = [:]
    /// 缺字时不许 CoreText 自己换字体，换成 LastResort 好认出来
    private(set) lazy var withoutFallback: CTFont = {
        let attributes = [kCTFontCascadeListAttribute: [CTFontDescriptorCreateWithNameAndSize("LastResort" as CFString, 0)]] as CFDictionary
        return CTFontCreateCopyWithAttributes(ctFont, 0, nil, CTFontDescriptorCreateWithAttributes(attributes))
    }()

    init(program: FontProgram, ctFont: CTFont, size: Double, specifiedSize: Double, ink: GlyphInk) {
        self.program = program
        self.ctFont = ctFont
        self.ink = ink
        self.size = size
        self.specifiedSize = specifiedSize
        coordinates = program.coordinates(of: ctFont)
        hasNonZeroCoordinates = coordinates.contains { $0 != 0 }
        scale = saturated(Float(size) * 65536)
        // 单精度除法的误差也要照搬，否则个别字距会差 1/65536
        let upem = Float(program.unitsPerEm)
        multiplier = Int64(Float(Int64(scale) << 16) / upem)
        floatMultiplier = Float(scale) / upem
    }

    deinit { for page in advancePages { page?.deallocate() } }

    // MARK: 字体单位换算

    @inline(__always) func scale(_ units: Int) -> Int32 { Int32(truncatingIfNeeded: (Int64(units) * multiplier + 32768) >> 16) }
    @inline(__always) func scaleFloat(_ units: Float) -> Float { units * floatMultiplier }
    @inline(__always) func scaleRounded(_ units: Float) -> Int32 { saturated((units * floatMultiplier).rounded()) }

    // MARK: 字形

    @inline(__always) func advance(_ glyph: UInt32) -> Int32 {
        guard glyph <= 0xFFFF else { return 0 }
        if let page = advancePages[Int(glyph >> 8)] { return page[Int(glyph & 0xFF)] }
        return fillAdvances(Int(glyph >> 8))[Int(glyph & 0xFF)]
    }

    private func fillAdvances(_ index: Int) -> UnsafeMutablePointer<Int32> {
        let page = UnsafeMutablePointer<Int32>.allocate(capacity: 256)
        if program.usesFileAdvances {
            // HarfBuzz 从没缩放的父字体换算过来，是向零截断，和别处的四舍五入不同
            for i in 0..<256 {
                let units = program.fileAdvance(UInt32(index << 8 | i), coordinates: coordinates)
                page[i] = Int32(truncatingIfNeeded: Int64(units) * Int64(scale) / Int64(program.unitsPerEm))
            }
        } else {
            let glyphs = (0..<256).map { CGGlyph(index << 8 | $0) }
            var advances = [CGSize](repeating: .zero, count: 256)
            CTFontGetAdvancesForGlyphs(ctFont, .horizontal, glyphs, &advances, 256)
            // Skia 先存成 Float 再乘 65536 取整，精度损失会进最后的宽度
            for i in 0..<256 { page[i] = fixed16(Float(advances[i].width)) }
        }
        advancePages[index] = page
        return page
    }

    /// 字符对应的字形；没有返回 0
    @inline(__always) func glyph(_ character: UInt32) -> UInt32 {
        // 行分隔符 / 段分隔符画成空格
        let character = character == 0x2028 || character == 0x2029 ? 0x20 : character
        let glyph = program.characterMap.glyph(character)
        return glyph == 0 && (character == 0x2010 || character == 0x2011) ? synthesizedHyphen(character) : glyph
    }

    /// U+2010 / U+2011 缺字时 CoreText 会给一个现成的连字符，Blink 特地放行这两个
    private func synthesizedHyphen(_ character: UInt32) -> UInt32 {
        if let known = synthesizedGlyphs[character] { return known }
        var unit = UniChar(character), glyph = CGGlyph(0)
        CTFontGetGlyphsForCharacters(ctFont, &unit, &glyph, 1)
        synthesizedGlyphs[character] = UInt32(glyph)
        return UInt32(glyph)
    }

    /// 字形墨迹（16.16，y 向上），只在字体没有记号锚点、要自己摆组合记号时用到
    func extents(_ glyph: UInt32) -> GlyphExtents? {
        guard glyph <= 0xFFFF else { return nil }
        let bounds = ink.bounds(CGGlyph(glyph))
        return GlyphExtents(xBearing: fixed16(bounds.left), yBearing: fixed16(bounds.top), width: fixed16(bounds.width), height: fixed16(-bounds.height))
    }
}

struct GlyphExtents {
    var xBearing: Int32 = 0
    var yBearing: Int32 = 0
    var width: Int32 = 0
    /// 向下为负
    var height: Int32 = 0
}

@inline(__always) func fixed16(_ value: Float) -> Int32 { saturated(value * 65536) }

/// 超出范围取边界值。位置的加减也一律用回绕运算：屏幕上的文字是别的程序输出的，几千个记号叠在一起也不能崩
@inline(__always) func saturated(_ value: Float) -> Int32 {
    guard value.magnitude < 2147483648 else { return value > 0 ? .max : value < 0 ? .min : 0 }
    return Int32(value)
}
