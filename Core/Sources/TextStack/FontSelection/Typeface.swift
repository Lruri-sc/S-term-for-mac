import CoreText
import Foundation

/// 一个字体面。同一个字体面全局只有一份，回退时靠它判断"这个字体已经试过了"。
final class Typeface {
    /// 字体文件里的一款字体，解析好的表按它共用
    struct Face: Hashable {
        let name: String
        let url: URL?
    }

    /// 两个 CTFont 完全一样才算同一个字体面（Skia 也这么分）。大小、来历（界面字体还是按名字找的）不同的不能混用：
    /// 系统挑回退字体、定光学尺寸时都看这些
    struct Key: Hashable {
        let font: CTFont
        static func == (a: Key, b: Key) -> Bool { CFEqual(a.font, b.font) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(font)) }
    }

    let program: FontProgram
    /// 系统逐字回退从这个字体出发
    let ctFont: CTFont
    let isBundled: Bool
    let isBold: Bool
    let isItalic: Bool
    let hasColorGlyphs: Bool
    let name: String
    let familyName: String

    private let opticalSize: Double

    init(_ font: CTFont, program: FontProgram, isBundled: Bool) {
        ctFont = font
        self.isBundled = isBundled
        self.program = program
        let traits = CTFontGetSymbolicTraits(font)
        let weight = ((CTFontCopyTraits(font) as? [CFString: Any])?[kCTFontWeightTrait] as? NSNumber)?.floatValue ?? 0
        isBold = isBundled ? SystemFontMatcher.cssWeight(weight) >= 600 : traits.contains(.traitBold)
        isItalic = traits.contains(.traitItalic)
        hasColorGlyphs = traits.contains(.traitColorGlyphs)
        name = CTFontCopyPostScriptName(font) as String
        familyName = CTFontCopyFamilyName(font) as String
        // 放大缩小时光学尺寸不跟着变
        let own = (CTFontCopyAttribute(font, Typeface.opticalSizeAttribute) as? NSNumber)?.doubleValue ?? 0
        opticalSize = own > 0 ? own : Double(CTFontGetSize(font))
    }

    static func face(of font: CTFont) -> Face {
        Face(name: CTFontCopyPostScriptName(font) as String, url: CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL)
    }

    /// 指定字号的实例：不让 CoreText 自己加字距、换光学尺寸（字距由整形器按 trak 表加）
    func instance(size: CGFloat) -> CTFont {
        let attributes = [Typeface.opticalSizeAttribute: opticalSize, Typeface.trackingAttribute: 0] as CFDictionary
        return CTFontCreateCopyWithAttributes(ctFont, size, nil, CTFontDescriptorCreateWithAttributes(attributes))
    }

    /// 有光学尺寸轴的可变字体，把它设成 CSS 字号（font-optical-sizing: auto）
    static func applyingOpticalSize(_ size: Double, to font: CTFont) -> CTFont {
        let axes = VariationAxis.all(of: font)
        guard let axis = axes.first(where: { $0.tag == tag("opsz") }) else { return font }
        let current = CTFontCopyVariation(font) as? [NSNumber: NSNumber] ?? [:]
        var variation: [NSNumber: NSNumber] = [:]
        for axis in axes { variation[NSNumber(value: axis.tag)] = current[NSNumber(value: axis.tag)] ?? NSNumber(value: axis.standard) }
        let key = NSNumber(value: tag("opsz")), wanted = min(max(size, axis.minimum), axis.maximum)
        guard variation[key]?.doubleValue != wanted else { return font }
        variation[key] = NSNumber(value: wanted)
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: variation] as CFDictionary)
        return CTFontCreateCopyWithAttributes(font, 0, nil, descriptor)
    }

    // CoreText 没公开的两个属性，Skia 也是这么用的
    private static let opticalSizeAttribute = "NSCTFontOpticalSizeAttribute" as CFString
    private static let trackingAttribute = "NSCTFontUnscaledTrackingAttribute" as CFString
}
