import Basics
import CoreText
import Foundation

/// 全部字体的入口：随包字体、系统字体，以及由它们衍生的各种缓存。整个 app 一份，只在主线程用。
public final class FontLibrary {
    public let locale: TextLocale
    let bundled: BundledFonts
    private(set) lazy var fallback = SystemFallback(library: self)
    let shaper: TextShaper

    private var programs: [Typeface.Face: FontProgram] = [:]
    private var typefaces: [Typeface.Key: Typeface] = [:]
    private var sizedFonts: [SizedKey: SizedFont] = [:]
    private var matches: [MatchKey: SizedFont?] = [:]

    private struct SizedKey: Hashable {
        let typeface: ObjectIdentifier
        let size: FontSize
        let syntheticBold: Bool
        let syntheticItalic: Bool
    }

    private struct MatchKey: Hashable {
        let family: String
        let style: FontStyle
        let size: FontSize
    }

    /// `bundledFonts`：放着 fonts.json 和字体文件的目录
    public init(bundledFonts directory: URL?, locale: TextLocale = .current) {
        self.locale = locale
        bundled = BundledFonts(directory: directory)
        shaper = TextShaper(locale: locale)
    }

    /// 解析配置里的 font-family。写得不合法返回 nil
    public func stack(_ families: String) -> FontStack? {
        guard FontFamilyList.parse(families) != nil else { return nil }
        // 图标字体是拼在字符串后面的：遇上没写完的引号会连带整条作废，和原版一样只剩标准字体
        let suffix = bundled.fallbackFamilies.map { ", \"\($0)\"" }.joined()
        return FontStack(library: self, families: FontFamilyList.parse(families + suffix) ?? [])
    }

    /// 系统里装了、卸了字体：按名字找过的、问过系统的结果都不算数了。已经拿在手里的 FontStack 不会变，要重新 `stack(_:)` 一次
    public func systemFontsChanged() {
        matches.removeAll()
        sizedFonts.removeAll()
        typefaces.removeAll()
        programs.removeAll()
        fallback = SystemFallback(library: self)
    }

    // MARK: 家族名 → 字体

    /// 随包字体。它们注册时没有声明粗体、斜体，要的时候一律合成
    func bundledFont(_ family: String, _ style: FontStyle, _ size: FontSize) -> SizedFont? {
        guard let typeface = bundled.typeface(family) else { return nil }
        return sizedFont(typeface, size, syntheticBold: style.isBold && !typeface.isBold, syntheticItalic: style.isItalic && !typeface.isItalic)
    }

    func systemFont(_ family: String, _ style: FontStyle, _ size: FontSize) -> SizedFont? {
        let key = MatchKey(family: family, style: style, size: size)
        if let known = matches[key] { return known }
        let pixelSize = CGFloat(size.effective)
        let isSystemUI = family == GenericFamily.systemUI.rawValue
        let matched = isSystemUI ? SystemFontMatcher.systemUI(style, size: pixelSize) : SystemFontMatcher.match(family, style, size: pixelSize)
        let font = matched.map { font -> SizedFont in
            let traits = CTFontGetSymbolicTraits(font)
            return sizedFont(font, size, syntheticBold: style.isBold && !traits.contains(.traitBold), syntheticItalic: style.isItalic && !traits.contains(.traitItalic))
        }
        matches[key] = font
        return font
    }

    /// 所有字体都不行时的最后一款
    func lastResort(_ style: FontStyle, _ size: FontSize) -> SizedFont? { systemFont("Times", style, size) ?? systemFont("Lucida Grande", style, size) }

    // MARK: 唯一化

    func sizedFont(_ font: CTFont, _ size: FontSize, syntheticBold: Bool, syntheticItalic: Bool) -> SizedFont {
        sizedFont(typeface(Typeface.applyingOpticalSize(size.specified, to: font)), size, syntheticBold: syntheticBold, syntheticItalic: syntheticItalic)
    }

    private func sizedFont(_ typeface: Typeface, _ size: FontSize, syntheticBold: Bool, syntheticItalic: Bool) -> SizedFont {
        let key = SizedKey(typeface: ObjectIdentifier(typeface), size: size, syntheticBold: syntheticBold, syntheticItalic: syntheticItalic)
        if let known = sizedFonts[key] { return known }
        let font = SizedFont(typeface, size: size, syntheticBold: syntheticBold, syntheticItalic: syntheticItalic, locale: locale)
        sizedFonts[key] = font
        return font
    }

    private func typeface(_ font: CTFont) -> Typeface {
        let key = Typeface.Key(font: font), face = Typeface.face(of: font)
        if let known = typefaces[key] { return known }
        let program = programs[face] ?? FontProgram(font)
        programs[face] = program
        let typeface = Typeface(font, program: program, isBundled: false)
        typefaces[key] = typeface
        return typeface
    }
}
