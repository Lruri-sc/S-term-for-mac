/// 各文种在通用流程之外的特殊处理
enum ScriptShaper {
    case standard
    /// 有 morx 的字体自己什么都管，整形器不插手
    case minimal
    case hebrew, thai, hangul, arabic
    /// 恩科、阿德拉姆等字母连写、但不重排的文种
    case joined
    /// 要按音节重排的文种，见 SyllabicShaping。indic 是印度系和高棉，universal 是其余的，两者对记号宽度的处理不同
    case indic, universal

    static func forScript(_ script: UInt32, substitutionScript: UInt32) -> ScriptShaper {
        let isGeneric = substitutionScript == tag("DFLT") || substitutionScript == tag("latn")
        switch script {
        case tag("Arab"): return .arabic
        case tag("Syrc"): return substitutionScript == tag("DFLT") ? .standard : .arabic
        case tag("Thai"), tag("Laoo"): return .thai
        case tag("Hang"): return .hangul
        case tag("Hebr"): return .hebrew
        case tag("Khmr"): return .indic
        case tag("Mymr"): return isGeneric || substitutionScript == tag("mymr") ? .standard : .universal
        case _ where isGeneric: return .standard
        case _ where indicScripts.contains(script): return substitutionScript & 0xFF == 0x33 ? .universal : .indic   // 标签以 3 结尾是第三代
        case _ where joinedScripts.contains(script): return .joined
        default: return syllabicScripts.contains(script) ? .universal : .standard
        }
    }

    private static let indicScripts: Set<UInt32> = [
        tag("Beng"), tag("Deva"), tag("Gujr"), tag("Guru"), tag("Knda"), tag("Mlym"), tag("Orya"), tag("Taml"), tag("Telu")
    ]
    private static let joinedScripts: Set<UInt32> = [
        tag("Adlm"), tag("Chrs"), tag("Rohg"), tag("Mand"), tag("Mani"), tag("Mong"), tag("Nkoo"), tag("Ougr"), tag("Phag"), tag("Phlp"), tag("Sogd")
    ]

    private static let syllabicScripts: Set<UInt32> = [
        tag("Tibt"), tag("Sinh"), tag("Buhd"), tag("Hano"), tag("Tglg"), tag("Tagb"), tag("Limb"), tag("Tale"), tag("Bugi"),
        tag("Khar"), tag("Sylo"), tag("Tfng"), tag("Bali"), tag("Cham"), tag("Kali"), tag("Lepc"), tag("Rjng"),
        tag("Saur"), tag("Sund"), tag("Egyp"), tag("Java"), tag("Kthi"), tag("Mtei"), tag("Lana"), tag("Tavt"), tag("Batk"), tag("Brah"),
        tag("Cakm"), tag("Plrd"), tag("Shrd"), tag("Takr"), tag("Dupl"), tag("Gran"), tag("Khoj"), tag("Sind"), tag("Mahj"),
        tag("Modi"), tag("Hmng"), tag("Sidd"), tag("Tirh"), tag("Ahom"), tag("Mult"), tag("Bhks"),
        tag("Marc"), tag("Newa"), tag("Gonm"), tag("Soyo"), tag("Zanb"), tag("Dogr"), tag("Gong"), tag("Maka"), tag("Medf"),
        tag("Sogo"), tag("Elym"), tag("Nand"), tag("Hmnp"), tag("Wcho"), tag("Diak"), tag("Kits"), tag("Yezi"),
        tag("Cpmn"), tag("Tnsa"), tag("Toto"), tag("Vith"), tag("Kawi"), tag("Nagm"), tag("Gara"), tag("Gukh"), tag("Krai"),
        tag("Onao"), tag("Sunu"), tag("Todr"), tag("Tutg"), tag("Berf"), tag("Sidt"), tag("Tayo"), tag("Tols")
    ]

    /// 组合记号自己的前进量怎么处理：定位之前清零、定位之后清零，还是保留
    enum MarkWidths { case zeroedEarly, zeroedLate, kept }

    var markWidths: MarkWidths {
        switch self {
        case .standard, .hebrew, .thai, .arabic: return .zeroedLate
        case .joined, .universal: return .zeroedEarly
        case .minimal, .hangul, .indic: return .kept
        }
    }

    var isSyllabic: Bool { self == .indic || self == .universal }

    /// 字体没给锚点时，自己估算记号的位置
    var positionsMarksByFallback: Bool {
        switch self {
        case .standard, .hebrew, .arabic, .hangul: return true
        case .minimal, .thai, .joined, .indic, .universal: return false
        }
    }

    /// GPOS 选中的文种不是它就整张不用
    var requiredPositioningScript: UInt32? { self == .hebrew ? tag("hebr") : nil }

    var normalizes: Bool { self != .hangul }

    // MARK: 特性

    static let arabicForms = [tag("isol"), tag("fina"), tag("fin2"), tag("fin3"), tag("medi"), tag("med2"), tag("init")]
    static let hangulForms = [tag("ljmo"), tag("vjmo"), tag("tjmo")]

    func collectFeatures(_ builder: inout FeatureMapBuilder) {
        switch self {
        case .arabic:
            // 各形态之间分阶段，ccmp 要在形态之前、连字要在形态之后
            builder.enable(tag("stch"))
            builder.pauseSubstitution()
            builder.enable(tag("ccmp"), .manualZWJ)
            builder.enable(tag("locl"), .manualZWJ)
            builder.pauseSubstitution()
            for form in ScriptShaper.arabicForms {
                builder.add(form, .manualZWJ)
                builder.pauseSubstitution()
            }
            builder.pauseSubstitution()
            builder.enable(tag("rlig"), .manualZWJ)
            builder.pauseSubstitution()
            builder.enable(tag("calt"), .manualZWJ)
            builder.pauseSubstitution()
            builder.enable(tag("liga"), .manualZWJ)
            builder.enable(tag("clig"), .manualZWJ)
            builder.enable(tag("mset"), .manualZWJ)
        case .joined:
            builder.pauseSubstitution()
            for feature in [tag("locl"), tag("ccmp"), tag("nukt")] { builder.enable(feature) }
            builder.enable(tag("akhn"), .manualZWJ)
            builder.pauseSubstitution()
            for feature in [tag("rkrf"), tag("abvf"), tag("blwf"), tag("half"), tag("pstf"), tag("vatu"), tag("cjct")] { builder.enable(feature, .manualZWJ) }
            builder.pauseSubstitution()
            for form in [tag("isol"), tag("init"), tag("medi"), tag("fina")] { builder.add(form) }
            builder.pauseSubstitution()
            for feature in [tag("abvs"), tag("blws"), tag("haln"), tag("pres"), tag("psts")] { builder.enable(feature, .manualZWJ) }
        case .hangul:
            for form in ScriptShaper.hangulForms { builder.add(form) }
        default:
            break
        }
    }

    func overrideFeatures(_ builder: inout FeatureMapBuilder) {
        // 有些字体把谚文字母的规则也塞进 calt，字母上要能单独关掉
        if self == .hangul { builder.add(tag("calt")) }
    }

    // MARK: 整形前改写文字

    func preprocess(_ buffer: ShapingBuffer, _ font: ShapingFont, plan: ShapePlan) {
        switch self {
        case .thai: ThaiShaping.preprocess(buffer, font, usesFallbackForms: plan.script == tag("Thai") && !plan.map.scripts[0].isExactMatch)
        case .hangul: HangulShaping.preprocess(buffer, font)
        case .joined: insertDottedCircles(buffer, font)
        default: break
        }
    }

    /// 前面没有字母可以附着的记号，垫一个虚线圈。返回 false：有这样的记号，但字体没有虚线圈
    @discardableResult
    func insertDottedCircles(_ buffer: ShapingBuffer, _ font: ShapingFont) -> Bool {
        let circle: UInt32 = 0x25CC
        func isOrphan(_ i: Int) -> Bool {
            guard buffer.info[i].isUnicodeMark, !buffer.info[i].isDefaultIgnorable else { return false }
            guard let base = (0..<i).last(where: { buffer.info[$0].codepoint & ~1 != 0x200C }) else { return true }
            return !canCarryMark(buffer.info[base])
        }
        guard (0..<buffer.count).contains(where: isOrphan) else { return true }
        guard font.glyph(circle) != 0 else { return false }
        buffer.clearOutput()
        while buffer.index < buffer.count {
            if isOrphan(buffer.index) {
                buffer.outputGlyph(circle)
                buffer.out[buffer.outCount - 1].unicodeProperties = CharacterTraits.properties(circle)
            }
            buffer.nextGlyph()
        }
        buffer.sync()
        return true
    }

    private func canCarryMark(_ base: GlyphInfo) -> Bool {
        if base.isDefaultIgnorable { return false }
        if GeneralCategory.isMark(base.category) || base.category == GeneralCategory.decimalNumber { return true }
        switch base.codepoint {
        case 0x25CC, 0x2015, 0x2022, 0x25FB...0x25FE: return true
        default: break
        }
        let category = ICU.property(base.codepoint, UnicodeProperty.indicSyllabicCategory)
        // 专门用来单独展示记号的底座：不断行空格、乘号、连接号等
        if category == 12 { return true }
        // avagraha 之类的符号不算字母
        if self == .indic && (category == 0 || category == 1 || category == 21) { return false }
        return GeneralCategory.isLetter(base.category)
    }

    func setUpMasks(_ buffer: ShapingBuffer, plan: ShapePlan) {
        switch self {
        case .arabic, .joined: ArabicShaping.setUpMasks(buffer, plan)
        case .hangul: HangulShaping.setUpMasks(buffer, plan)
        default: break
        }
    }

    func reorderMarks(_ buffer: ShapingBuffer, _ start: Int, _ end: Int) {
        switch self {
        case .hebrew: HebrewShaping.reorderMarks(buffer, start, end)
        case .arabic: ArabicShaping.reorderMarks(buffer, start, end)
        default: break
        }
    }

    func compose(_ first: UInt32, _ second: UInt32, plan: ShapePlan) -> UInt32? {
        if let composed = ICU.compose(first, second) { return composed }
        return self == .hebrew && !plan.hasPositioningMarks ? HebrewShaping.presentationForm(first, second) : nil
    }
}
