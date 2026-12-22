/// 一个字体在某种文种、方向、特性组合下怎么整形（对应 hb_ot_shape_plan_t）。编译一次，之后反复用。
final class ShapePlan {
    struct Key: Hashable {
        var script: UInt32
        var isRightToLeft: Bool
        /// OpenType 语言标签，最合适的在前
        var languages: [UInt32]
        var features: Features

        enum Features: Hashable {
            /// 什么都不点名，只有整形器默认开的
            case none
            /// 网页正文；`disablesLigatures`：letter-spacing 不是 0；`trimsPunctuation`：有全角标点要挤成半角
            case text(disablesLigatures: Bool, trimsPunctuation: Bool)
        }
    }

    let script: UInt32
    let map: FeatureMap
    let shaper: ScriptShaper
    let disablesLigatures: Bool

    let usesMetamorphosis: Bool
    let usesPositioning: Bool
    let usesExtendedKerning: Bool
    let usesKerning: Bool
    let usesTracking: Bool
    /// 字距由 GPOS 的 kern 特性提供
    let hasPositioningKern: Bool

    let kernMask: UInt32
    let mirrorMask: UInt32
    let halfWidthMask: UInt32
    let fractionMasks: (fraction: UInt32, numerator: UInt32, denominator: UInt32)
    let metamorphosisFlags: [Int]

    let markWidths: ScriptShaper.MarkWidths
    let shiftsZeroedMarks: Bool
    let positionsMarksByFallback: Bool
    let hasPositioningMarks: Bool

    /// 这套方案对普通字符什么都不做：字形就是 cmap 的结果，宽度就是前进量
    let isTrivial: Bool

    init(_ key: Key, program: FontProgram, coordinates: [Int]) {
        script = key.script
        let tables = [program.substitution, program.positioning]
        let scriptTags = OpenTypeTags.scripts(for: key.script)
        // 用哪个整形器要看 GSUB 里实际选中的文种
        let chosen = program.substitution.selectScript(scriptTags)
        let natural = ScriptShaper.forScript(key.script, substitutionScript: chosen.tag)
        let hasMetamorphosis = program.metamorphosis != nil
        shaper = hasMetamorphosis && natural != .standard ? .minimal : natural

        let settings = ShapePlan.settings(key.features)
        disablesLigatures = settings.contains { $0.tag == tag("liga") && $0.value == 0 }
        var builder = FeatureMapBuilder()
        builder.enable(tag("rvrn"))
        builder.pauseSubstitution()
        if key.isRightToLeft {
            builder.enable(tag("rtla"))
            builder.add(tag("rtlm"))
        } else {
            builder.enable(tag("ltra"))
            builder.enable(tag("ltrm"))
        }
        for feature in [tag("frac"), tag("numr"), tag("dnom")] { builder.add(feature) }
        builder.enable(tag("rand"), .random, value: 255)
        builder.enable(tag("Harf"))
        builder.enable(tag("HARF"))
        shaper.collectFeatures(&builder)
        builder.enable(tag("Buzz"))
        builder.enable(tag("BUZZ"))
        for feature in [tag("abvm"), tag("blwm"), tag("ccmp"), tag("locl")] { builder.add(feature, .global) }
        for feature in [tag("mark"), tag("mkmk")] { builder.add(feature, .globalManualJoiners) }
        for feature in [tag("rlig"), tag("calt"), tag("clig"), tag("curs"), tag("dist")] { builder.add(feature, .global) }
        builder.add(tag("kern"), [.global, .hasFallback])
        for feature in [tag("liga"), tag("rclt")] { builder.add(feature, .global) }
        for setting in settings { builder.add(setting.tag, setting.range == nil ? .global : [], value: setting.value) }
        shaper.overrideFeatures(&builder)
        let map = builder.compile(tables: tables, scriptTags: scriptTags, languageTags: key.languages, coordinates: coordinates)
        self.map = map

        usesMetamorphosis = hasMetamorphosis
        metamorphosisFlags = program.metamorphosis?.chainFlags(for: settings) ?? []
        kernMask = map.mask(tag("kern"))
        mirrorMask = map.oneMask(tag("rtlm"))
        halfWidthMask = map.mask(tag("halt"))
        fractionMasks = (map.oneMask(tag("frac")), map.oneMask(tag("numr")), map.oneMask(tag("dnom")))
        hasPositioningMarks = map.oneMask(tag("mark")) != 0

        // 谁来定位：GPOS、kerx、kern 三选一（kern 可以叠加在不含字距的 GPOS 上）
        let isPositioningDisabled = shaper.requiredPositioningScript.map { $0 != map.scripts[1].tag } ?? false
        let hasSubstitution = !hasMetamorphosis && program.substitution.hasData
        let hasPositioning = !isPositioningDisabled && program.positioning.hasData
        let hasPositioningKern = map.feature(tag("kern"))?.indices[1] != nil
        var extendedKerning = program.extendedKerning != nil && !(hasSubstitution && hasPositioning)
        let positioning = !extendedKerning && hasPositioning
        var kerning = false
        if !extendedKerning && (!hasPositioningKern || !positioning) {
            if program.extendedKerning != nil {
                extendedKerning = true
            } else if program.kerning != nil {
                kerning = natural.positionsMarksByFallback
            }
        }
        usesPositioning = positioning && !extendedKerning
        self.hasPositioningKern = hasPositioningKern && usesPositioning
        usesExtendedKerning = extendedKerning
        usesKerning = kerning
        usesTracking = program.tracking != nil

        markWidths = extendedKerning || kerning && program.kerning?.hasStateMachine == true ? .kept : shaper.markWidths
        let leavesMarksAlone = usesPositioning || extendedKerning || kerning && program.kerning?.hasCrossStream == true
        positionsMarksByFallback = !leavesMarksAlone && natural.positionsMarksByFallback
        // Apple Color Emoji 靠"不挪"来拼表情序列
        shiftsZeroedMarks = !leavesMarksAlone && !hasMetamorphosis

        isTrivial = !hasMetamorphosis && !usesExtendedKerning && !usesKerning && !usesTracking && shaper == .standard
            && map.stages.allSatisfy { $0.allSatisfy { $0.isEmpty } }
    }

    private static func settings(_ features: Key.Features) -> [FeatureSetting] {
        guard case let .text(disablesLigatures, trimsPunctuation) = features else { return [] }
        var settings: [FeatureSetting] = []
        if disablesLigatures { settings += [tag("liga"), tag("clig"), tag("calt")].map { FeatureSetting(tag: $0, value: 0, range: nil) } }
        settings.append(FeatureSetting(tag: tag("chws"), value: 1, range: nil))
        // 具体作用在哪几个字上由整形时的掩码决定，这里只登记"会用到"
        if trimsPunctuation { settings.append(FeatureSetting(tag: tag("halt"), value: 1, range: 0..<0)) }
        return settings
    }
}

/// Unicode 的文种 / 语言代码 → OpenType 标签
enum OpenTypeTags {
    static func scripts(for script: UInt32) -> [UInt32] {
        // 印度系文种有第二、三代标签，新的优先
        let indic: [UInt32: UInt32] = [
            tag("Beng"): tag("bng2"), tag("Deva"): tag("dev2"), tag("Gujr"): tag("gjr2"), tag("Guru"): tag("gur2"), tag("Knda"): tag("knd2"),
            tag("Mlym"): tag("mlm2"), tag("Orya"): tag("ory2"), tag("Taml"): tag("tml2"), tag("Telu"): tag("tel2"), tag("Mymr"): tag("mym2")
        ]
        let old = oldTag(script)
        guard let second = indic[script] else { return [old] }
        return script == tag("Mymr") ? [second, old] : [second + 1, second, old]
    }

    private static func oldTag(_ script: UInt32) -> UInt32 {
        switch script {
        case tag("Zyyy"), tag("Zinh"): return tag("DFLT")
        case tag("Hira"), tag("Hrkt"): return tag("kana")
        case tag("Laoo"): return tag("lao ")
        case tag("Yiii"): return tag("yi  ")
        case tag("Nkoo"): return tag("nko ")
        case tag("Vaii"): return tag("vai ")
        default: return script | 0x20000000
        }
    }
}
