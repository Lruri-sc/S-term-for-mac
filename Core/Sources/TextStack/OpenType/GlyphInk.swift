import CoreText

/// 字形的墨迹范围（像素，y 向上）。摆放组合记号、判断标点占哪半边时用。
///
/// Skia 一律取 64 像素大小的轮廓再缩放，合成粗体也是在那个大小上描边；曲线的控制点算在范围里。
final class GlyphInk {
    struct Bounds: Equatable {
        var left: Float = 0
        var right: Float = 0
        var bottom: Float = 0
        var top: Float = 0
        var width: Float { right - left }
        var height: Float { top - bottom }
    }

    private static let outlineSize: CGFloat = 64
    private static let slant = CGAffineTransform(a: 1, b: 0, c: 0.25, d: 1, tx: 0, ty: 0)

    private let font: CTFont
    private let isBold: Bool
    private let isItalic: Bool
    private let hasOutlines: Bool
    private let makeOutlineFont: (CGFloat) -> CTFont
    private lazy var outlineFont = makeOutlineFont(GlyphInk.outlineSize)
    private var known: [CGGlyph: Bounds] = [:]

    /// `resized` 按给定字号另造一份同样的字体
    init(font: CTFont, syntheticBold: Bool, syntheticItalic: Bool, hasColorGlyphs: Bool, resized: @escaping (CGFloat) -> CTFont) {
        self.font = font
        isBold = syntheticBold
        isItalic = syntheticItalic
        hasOutlines = !hasColorGlyphs
        makeOutlineFont = resized
    }

    func bounds(_ glyph: CGGlyph) -> Bounds {
        if let bounds = known[glyph] { return bounds }
        let bounds = outlineBounds(glyph) ?? maskBounds(glyph)
        known[glyph] = bounds
        return bounds
    }

    private func outlineBounds(_ glyph: CGGlyph) -> Bounds? {
        guard hasOutlines else { return nil }
        var slant = isItalic ? GlyphInk.slant : .identity
        guard let path = CTFontCreatePathForGlyph(outlineFont, glyph, &slant) else { return nil }
        guard !path.isEmpty else { return Bounds() }
        var box = path.boundingBox
        if isBold {
            let stroke = path.copy(strokingWithWidth: GlyphInk.outlineSize / 32, lineCap: .butt, lineJoin: .miter, miterLimit: 4)
            if !stroke.isEmpty { box = box.union(stroke.boundingBox) }
        }
        let scale = Float(CTFontGetSize(font)) / Float(GlyphInk.outlineSize)
        return Bounds(left: Float(box.minX) * scale, right: Float(box.maxX) * scale, bottom: Float(box.minY) * scale, top: Float(box.maxY) * scale)
    }

    /// 没有轮廓的字形（彩色表情）用位图掩膜的范围：外扩到整像素，四周再各加一个像素
    private func maskBounds(_ glyph: CGGlyph) -> Bounds {
        var glyph = glyph
        var box = CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, nil, 1)
        if isItalic { box = box.applying(GlyphInk.slant) }
        guard !box.isEmpty else { return Bounds() }
        box = box.integral.insetBy(dx: -1, dy: -1)
        return Bounds(left: Float(box.minX), right: Float(box.maxX), bottom: Float(box.minY), top: Float(box.maxY))
    }
}
