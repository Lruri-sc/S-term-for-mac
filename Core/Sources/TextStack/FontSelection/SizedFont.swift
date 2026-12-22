import Basics
import CoreText

/// 字号的三种写法，Blink 在不同地方用不同的一种
struct FontSize: Hashable {
    /// CSS 里写的字号（css）
    let specified: Double
    /// 乘上缩放比之后（dev）
    let computed: Float

    init(css: Double, scale: Double) {
        specified = css > 0 ? min(css, FontSize.maximum) : 0
        computed = min(Float(specified) * Float(scale), Float(FontSize.maximum))
    }

    /// 样式表里写得再大也只算到这么多
    private static let maximum = 10000.0

    /// 真正用来排字的：截到两位小数
    var effective: Float { (computed * 100).rounded(.down) / 100 }
    /// 找回退字体时用的
    var rounded: Float { (computed + 0.5).rounded(.down) }
}

/// 一个字体面配上字号和合成样式，可以直接拿来排字（对应 Blink 的 SimpleFontData）
final class SizedFont {
    let typeface: Typeface
    let face: FontFace
    let shaping: ShapingFont
    let ink: GlyphInk
    let metrics: FontMetrics
    let spaceGlyph: UInt32
    let spaceWidth: Float
    private(set) lazy var punctuation = PunctuationShapes(font: self, locale: locale)

    private let locale: TextLocale

    init(_ typeface: Typeface, size: FontSize, syntheticBold: Bool, syntheticItalic: Bool, locale: TextLocale) {
        self.typeface = typeface
        self.locale = locale
        let pixelSize = Double(size.effective)
        // CoreText 把 0 当成"默认字号"，给它一个小到看不见的
        let font = typeface.instance(size: max(pixelSize, 0.001))
        face = FontFace(ctFont: font, pixelSize: pixelSize, syntheticBold: syntheticBold, syntheticItalic: syntheticItalic,
                        hasColorGlyphs: typeface.hasColorGlyphs)
        ink = GlyphInk(font: font, syntheticBold: syntheticBold, syntheticItalic: syntheticItalic, hasColorGlyphs: typeface.hasColorGlyphs,
                       resized: typeface.instance)
        shaping = ShapingFont(program: typeface.program, ctFont: font, size: pixelSize, specifiedSize: size.specified, ink: ink)
        metrics = FontMetrics(font, familyName: typeface.familyName)
        spaceGlyph = shaping.glyph(0x20)
        // 有 trak 表的字体（系统界面字体），整形用的是字体文件里的宽度，和 CoreText 报的略有出入；制表位等按后者算
        var glyph = CGGlyph(truncatingIfNeeded: spaceGlyph)
        spaceWidth = Float(CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1))
    }
}
