import CoreText
import Foundation

/// 字体列表里都没有这个字时，问系统要一款有的（对应 Blink 的 font_cache_mac.mm）
final class SystemFallback {
    private unowned let library: FontLibrary
    /// 问一次系统要几十微秒，同一个字的答案不会变
    private var substitutes: [SubstituteKey: SizedFont?] = [:]
    /// 汉字的结果会被后面的汉字沿用，所以同一个字用哪款字体和之前问过什么有关
    private var ideographFonts: [IdeographKey: SizedFont] = [:]

    private struct SubstituteKey: Hashable {
        let character: UInt32
        let primary: ObjectIdentifier
        let style: FontStyle
        let size: FontSize
    }

    private struct IdeographKey: Hashable {
        let primary: String
        let style: FontStyle
        let size: Float
    }

    init(library: FontLibrary) { self.library = library }

    /// `primary`：字体列表里的第一款，系统从它出发找
    func font(for character: UInt32, primary: SizedFont, style: FontStyle, size: FontSize, priority: FontPriority = .text) -> SizedFont? {
        let category = CharacterTraits.category(character)
        guard category != GeneralCategory.privateUse, !isNonCharacter(character) else { return nil }
        if priority == .emoji || priority == .emojiWithSelector, let font = library.systemFont("Apple Color Emoji", style, size) { return font }

        var key: IdeographKey?
        if ICU.has(UnicodeProperty.ideographic, character) {
            let made = IdeographKey(primary: primary.typeface.name, style: style, size: size.effective)
            if let known = ideographFonts[made] {
                if known.shaping.program.characterMap.glyph(character) != 0 { return known }
            } else {
                key = made
            }
        }
        guard let font = substitute(for: character, primary: primary, style: style, size: size) else { return nil }
        if let key { ideographFonts[key] = font }
        return font
    }

    private func isNonCharacter(_ character: UInt32) -> Bool { character & 0xFFFE == 0xFFFE || (0xFDD0...0xFDEF).contains(character) }

    private func substitute(for character: UInt32, primary: SizedFont, style: FontStyle, size: FontSize) -> SizedFont? {
        let key = SubstituteKey(character: character, primary: ObjectIdentifier(primary), style: style, size: size)
        if let known = substitutes[key] { return known }
        let font = findSubstitute(for: character, primary: primary, style: style, size: size)
        substitutes[key] = .some(font)
        return font
    }

    private func findSubstitute(for character: UInt32, primary: SizedFont, style: FontStyle, size: FontSize) -> SizedFont? {
        let string = String(Character(Unicode.Scalar(character) ?? "\u{FFFD}")) as CFString
        let range = CFRange(location: 0, length: CFStringGetLength(string)), pixelSize = CGFloat(size.rounded)
        var font = CTFontCreateForString(primary.typeface.ctFont, string, range)
        guard CTFontCopyPostScriptName(font) as String != "LastResort" else { return nil }

        // 要的是文字样式，系统却给了彩色表情：改从单色的 Apple Symbols 出发再找一次
        if isColorEmoji(font), ICU.has(UnicodeProperty.emoji, character) {
            let cascade = CTFontCopyDefaultCascadeListForLanguages(font, ["en"] as CFArray) ?? [] as CFArray
            let attributes = [kCTFontNameAttribute: "Apple Symbols", kCTFontCascadeListAttribute: cascade] as CFDictionary
            let symbols = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes), pixelSize, nil)
            font = CTFontCreateForString(symbols, string, range)
        }

        var wanted = CTFontGetSymbolicTraits(primary.typeface.ctFont)
        if primary.face.syntheticBold { wanted.insert(.traitBold) }
        if primary.face.syntheticItalic { wanted.insert(.traitItalic) }
        var traits = CTFontGetSymbolicTraits(font)
        let compared: CTFontSymbolicTraits = [.traitItalic, .traitBold, .traitCondensed, .traitExpanded]
        let weight = SystemFallback.weight(of: font)
        if !wanted.symmetricDifference(traits).isDisjoint(with: compared) || weight != style.coreTextWeight,
           let better = sibling(of: font, traits: wanted, weight: style.coreTextWeight, size: pixelSize) {
            let betterTraits = CTFontGetSymbolicTraits(better)
            if betterTraits != traits || SystemFallback.weight(of: better) != weight,
               CFCharacterSetIsLongCharacterMember(CTFontCopyCharacterSet(better), character) {
                font = better
                traits = betterTraits
            }
        }
        return library.sizedFont(font, size, syntheticBold: wanted.contains(.traitBold) && !traits.contains(.traitBold),
                                 syntheticItalic: wanted.contains(.traitItalic) && !traits.contains(.traitItalic))
    }

    /// 同一家族里更接近所要样式的那一款
    private func sibling(of font: CTFont, traits: CTFontSymbolicTraits, weight: Float, size: CGFloat) -> CTFont? {
        let attributes: [CFString: Any] = [
            kCTFontFamilyNameAttribute: CTFontCopyFamilyName(font),
            kCTFontTraitsAttribute: [kCTFontSymbolicTrait: NSNumber(value: traits.rawValue), kCTFontWeightTrait: NSNumber(value: weight)]
        ]
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
    }

    private func isColorEmoji(_ font: CTFont) -> Bool {
        let family = CTFontCopyName(font, kCTFontFamilyNameKey) as String? ?? ""
        return ["Apple Color Emoji", ".Apple Color Emoji UI"].contains { family.caseInsensitiveCompare($0) == .orderedSame }
    }

    private static func weight(of font: CTFont) -> Float {
        ((CTFontCopyTraits(font) as? [CFString: Any])?[kCTFontWeightTrait] as? NSNumber)?.floatValue ?? 0
    }
}
