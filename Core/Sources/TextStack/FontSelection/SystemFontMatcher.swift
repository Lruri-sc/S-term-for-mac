import AppKit
import CoreText

/// 只有常规 / 粗体、正体 / 斜体四种要求；粗体 = 700，常规 = 400
struct FontStyle: Hashable {
    var isBold = false
    var isItalic = false

    var weight: Int { isBold ? 700 : 400 }
    /// CoreText 用 -1…1 表示字重
    var coreTextWeight: Float { isBold ? 0.40 : 0 }

    var symbolicTraits: CTFontSymbolicTraits {
        var traits: CTFontSymbolicTraits = []
        if isBold { traits.insert(.traitBold) }
        if isItalic { traits.insert(.traitItalic) }
        return traits
    }
}

/// 按名字在系统里找字体（对应 Blink 的 font_matcher_mac.mm）
enum SystemFontMatcher {
    /// 方正喵呜在系统里只叫 FZMiaoWu-GBK。这两个是原版随包带它时起的名字，配置里写了照样认
    private static let otherNames = ["fzmiaowu": "FZMiaoWu-GBK", "方正喵呜_gbk": "FZMiaoWu-GBK"]

    /// 先当家族名找，再当 PostScript 名找，最后看是不是别名
    static func match(_ name: String, _ style: FontStyle, size: CGFloat) -> CTFont? {
        // 点开头的是系统私有字体，只能走 system-ui
        guard !name.isEmpty, !name.hasPrefix("."), name.caseInsensitiveCompare("LastResort") != .orderedSame else { return nil }
        if let font = bestMember(ofFamily: name, style, size: size) { return font }
        if let font = matchPostScriptName(name, style, size: size) { return font }
        return otherNames[name.lowercased()].flatMap { bestMember(ofFamily: $0, style, size: size) }
    }

    static func systemUI(_ style: FontStyle, size: CGFloat) -> CTFont? {
        guard var font = CTFontCreateUIFontForLanguage(.system, size, nil) else { return nil }
        let traits = style.symbolicTraits
        if !traits.isEmpty { font = CTFontCreateCopyWithSymbolicTraits(font, size, nil, traits, traits) ?? font }
        guard style.isBold else { return font }
        let weight = VariationAxis.all(of: font).first { $0.tag == tag("wght") }.map { min(max(700, $0.minimum), $0.maximum) } ?? 700
        let attributes = [kCTFontVariationAttribute: [NSNumber(value: tag("wght")): NSNumber(value: Float(weight))]]
        return CTFontCreateCopyWithAttributes(font, size, nil, CTFontDescriptorCreateWithAttributes(attributes as CFDictionary))
    }

    // MARK: 家族里挑最合适的一个

    private struct Candidate {
        let name: String
        let traits: CTFontSymbolicTraits
        let weight: Int
    }

    private static let comparedTraits: CTFontSymbolicTraits = [.traitItalic, .traitBold, .traitCondensed, .traitExpanded]

    private static func bestMember(ofFamily family: String, _ style: FontStyle, size: CGFloat) -> CTFont? {
        var best: Candidate?
        for member in NSFontManager.shared.availableMembers(ofFontFamily: family) ?? [] {
            guard let name = member.first as? String else { continue }
            let candidate = describe(name)
            guard best == nil || isBetter(candidate, than: best!, for: style) else { continue }
            best = candidate
            if candidate.weight == style.weight && candidate.traits == style.symbolicTraits { break }
        }
        return best.map { CTFontCreateWithName($0.name as CFString, size, nil) }
    }

    private static func describe(_ name: String) -> Candidate {
        let descriptor = CTFontDescriptorCreateWithNameAndSize(name as CFString, 0)
        let traits = CTFontDescriptorCopyAttribute(descriptor, kCTFontTraitsAttribute) as? [CFString: Any] ?? [:]
        let symbolic = CTFontSymbolicTraits(rawValue: (traits[kCTFontSymbolicTrait] as? NSNumber)?.uint32Value ?? 0)
        let weight = (traits[kCTFontWeightTrait] as? NSNumber).map { cssWeight($0.floatValue) } ?? 400
        return Candidate(name: name, traits: symbolic.intersection(comparedTraits), weight: weight)
    }

    private static func isBetter(_ candidate: Candidate, than chosen: Candidate, for style: FontStyle) -> Bool {
        for trait in [CTFontSymbolicTraits.traitCondensed, .traitExpanded, .traitItalic] {
            let wanted = style.symbolicTraits.contains(trait)
            let isChosenWrong = chosen.traits.contains(trait) != wanted, isCandidateWrong = candidate.traits.contains(trait) != wanted
            if isChosenWrong != isCandidateWrong { return isChosenWrong }
        }
        // CSS 的字重匹配：要粗的先往更粗找，要常规的先在 400…500 里找，再往细找
        func rank(_ weight: Int) -> Int {
            if style.isBold { return weight >= style.weight ? 0 : 1 }
            return (style.weight...500).contains(weight) ? 0 : weight < style.weight ? 1 : 2
        }
        let chosenRank = rank(chosen.weight), candidateRank = rank(candidate.weight)
        if chosenRank != candidateRank { return candidateRank < chosenRank }
        return abs(candidate.weight - style.weight) < abs(chosen.weight - style.weight)
    }

    static func cssWeight(_ weight: Float) -> Int {
        let steps: [(limit: Float, weight: Int)] = [
            (-0.70, 100), (-0.45, 200), (-0.10, 300), (0.10, 400), (0.27, 500), (0.35, 600), (0.50, 700), (0.60, 800), (1, 900)
        ]
        return weight < -1 ? 400 : steps.first { weight <= $0.limit }?.weight ?? 400
    }

    // MARK: PostScript 名

    private static func matchPostScriptName(_ name: String, _ style: FontStyle, size: CGFloat) -> CTFont? {
        let manager = NSFontManager.shared
        guard let exactName = manager.availableFonts.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }),
              let font = NSFont(name: exactName, size: size) else { return nil }
        var wanted: NSFontTraitMask = []
        if style.isBold { wanted.insert(.boldFontMask) }
        if style.isItalic { wanted.insert(.italicFontMask) }
        if manager.traits(of: font).isSuperset(of: wanted) { return manager.convert(font, toHaveTrait: wanted) as CTFont }
        return font.familyName.flatMap { bestMember(ofFamily: $0, style, size: size) }
    }
}

struct VariationAxis {
    let tag: UInt32
    let minimum: Double
    let maximum: Double
    let standard: Double

    static func all(of font: CTFont) -> [VariationAxis] {
        (CTFontCopyVariationAxes(font) as? [[CFString: Any]] ?? []).compactMap { axis in
            guard let tag = axis[kCTFontVariationAxisIdentifierKey] as? NSNumber,
                  let minimum = axis[kCTFontVariationAxisMinimumValueKey] as? NSNumber,
                  let maximum = axis[kCTFontVariationAxisMaximumValueKey] as? NSNumber,
                  let standard = axis[kCTFontVariationAxisDefaultValueKey] as? NSNumber else { return nil }
            return VariationAxis(tag: tag.uint32Value, minimum: minimum.doubleValue, maximum: maximum.doubleValue, standard: standard.doubleValue)
        }
    }
}
