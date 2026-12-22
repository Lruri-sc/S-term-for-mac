import Basics
import CoreGraphics
import CoreText
import Foundation

/// 把单个字形画成掩膜，逐像素复刻 Skia 的 macOS 字形管线。
enum GlyphRasterizer {
    static let opaqueBitmapInfo = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    static let premultipliedBitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    /// 光栅化用的字体，照 Skia 的 SkCTFontCreateExactCopy：关掉按字号调字距的 'trak' 表（小号的 Apple Color Emoji
    /// 会因此整体右移零点几个像素），换字号时光学字号不变。
    static func exactCopy(of face: FontFace, size: Double) -> FontFace {
        let opticalSize = "NSCTFontOpticalSizeAttribute"
        let inherited = CTFontCopyAttribute(face.ctFont, opticalSize as CFString) as? NSNumber
        let attributes: [String: Any] = [
            opticalSize: inherited.map(\.doubleValue).flatMap { $0 > 0 ? $0 : nil } ?? CTFontGetSize(face.ctFont),
            "NSCTFontUnscaledTrackingAttribute": 0
        ]
        let font = CTFontCreateCopyWithAttributes(face.ctFont, size, nil, CTFontDescriptorCreateWithAttributes(attributes as CFDictionary))
        return FontFace(ctFont: font, pixelSize: size, syntheticBold: face.syntheticBold, syntheticItalic: face.syntheticItalic, hasColorGlyphs: face.hasColorGlyphs)
    }

    /// 排版时登记的字形范围，相对基线原点，y 向下：单色字形是轮廓的外框，彩色字形没有轮廓，用掩膜的外框
    static func extent(of glyph: CGGlyph, face: FontFace) -> DeviceRect? {
        if face.hasColorGlyphs {
            return box(glyph, face: face, offset: 0).map { DeviceRect(PixelRect(x: $0.left, y: $0.top, width: $0.width, height: $0.height)) }
        }
        return FauxBold.finalOutline(glyph, face: face)?.controlBounds.map { DeviceRect(left: Double($0.min.x), top: Double($0.min.y), right: Double($0.max.x), bottom: Double($0.max.y)) }
    }

    /// 单色字形的覆盖率掩膜。`offset` 是原点在像素里的横向位置（0..<1），`level` 是 `TextGamma.level`。没有墨迹时返回 nil。
    static func rasterize(_ glyph: CGGlyph, face: FontFace, offset: Double, level: Int) -> GlyphMask? {
        if face.pixelSize < LargeGlyph.pixelSize {
            let mask = face.syntheticBold ? FauxBold.mask(glyph, face: face, offset: Float(offset), level: level) : outlineMask(glyph, face: face, offset: offset, level: level)
            guard let mask, max(mask.width, mask.height) > LargeGlyph.maskSide else { return mask }
        }
        return LargeGlyph.mask(glyph, face: face, offset: offset)
    }

    /// 合成斜体：基线不动，往右切 1/4
    static func textMatrix(_ face: FontFace) -> CGAffineTransform {
        CGAffineTransform(a: 1, b: 0, c: face.syntheticItalic ? 0.25 : 0, d: 1, tx: 0, ty: 0)
    }

    private struct Box {
        var left: Int, top: Int, width: Int, height: Int
    }

    private static func box(_ glyph: CGGlyph, face: FontFace, offset: CGFloat) -> Box? {
        var glyph = glyph
        var bounds = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(face.ctFont, .horizontal, &glyph, &bounds, 1)
        bounds = bounds.applying(textMatrix(face))
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(face.ctFont, .horizontal, &glyph, &advance, 1)
        // 零宽空格之类会报出一个巨大的假边界
        if advance == .zero, CTFontCreatePathForGlyph(face.ctFont, glyph, nil)?.isEmpty ?? true { return nil }
        guard !bounds.isEmpty, bounds.width.isFinite, bounds.height.isFinite else { return nil }
        // 四周各留 1 像素给字体平滑加粗出来的边
        let left = Int(Float(bounds.minX).rounded(.down)) - 1
        let right = Int((Float(bounds.minX) + Float(bounds.width) + Float(offset)).rounded(.up)) + 1
        let top = Int((-Float(bounds.maxY)).rounded(.down)) - 1
        let bottom = Int((-Float(bounds.minY)).rounded(.up)) + 1
        guard right - left <= maximumSide, bottom - top <= maximumSide else { return nil }
        return Box(left: left, top: top, width: right - left, height: bottom - top)
    }

    /// 再大就不可能是正常字形了，防着坏字体把内存撑爆
    static let maximumSide = 8192

    private static func draw(_ glyph: CGGlyph, face: FontFace, box: Box, offset: CGFloat, into pixels: UnsafeMutableRawPointer, bitmapInfo: UInt32, foreground: RGBA, smooth: Bool) {
        guard let context = CGContext(data: pixels, width: box.width, height: box.height, bitsPerComponent: 8, bytesPerRow: box.width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo) else { return }
        context.setAllowsFontSubpixelQuantization(false)
        context.setShouldSubpixelQuantizeFonts(false)
        context.setAllowsFontSubpixelPositioning(true)
        context.setShouldSubpixelPositionFonts(true)
        context.setTextDrawingMode(.fill)
        context.setFillColor(red: CGFloat(foreground.r) / 255, green: CGFloat(foreground.g) / 255, blue: CGFloat(foreground.b) / 255, alpha: 1)
        context.setShouldAntialias(true)
        context.setShouldSmoothFonts(smooth)
        let matrix = textMatrix(face)
        context.textMatrix = matrix
        var glyph = glyph
        var origin = CGPoint(x: CGFloat(-box.left) + offset, y: CGFloat(box.top + box.height)).applying(matrix.inverted())
        CTFontDrawGlyphs(face.ctFont, &glyph, &origin, 1, context)
    }

    private static func outlineMask(_ glyph: CGGlyph, face: FontFace, offset: Double, level: Int) -> GlyphMask? {
        guard let box = box(glyph, face: face, offset: offset) else { return nil }
        let smooth = FontSmoothing.current != .none
        let mask = GlyphMask(format: .coverage, left: box.left, top: box.top, width: box.width, height: box.height)
        withUnsafeTemporaryAllocation(of: UInt32.self, capacity: box.width * box.height) { pixels in
            pixels.initialize(repeating: 0xFFFF_FFFF)
            draw(glyph, face: face, box: box, offset: offset, into: pixels.baseAddress!, bitmapInfo: opaqueBitmapInfo, foreground: .black, smooth: smooth)
            TextGamma.tables.withUnsafeBufferPointer { tables in
                let gamma = tables.baseAddress! + level * 256
                let out = mask.bytes.assumingMemoryBound(to: UInt8.self)
                for y in 0..<box.height {
                    for x in 0..<box.width {
                        let p = pixels[y * box.width + x]
                        func coverage(_ v: UInt32) -> Int {
                            // 平滑过的黑字按 2.0 的 gamma 画出来，先换回线性覆盖率
                            smooth ? 255 - Int(v * v + 128) / 255 : 255 - Int(v)
                        }
                        let luminance = coverage(p >> 16 & 255) * 54 + coverage(p >> 8 & 255) * 183 + coverage(p & 255) * 19
                        out[y * mask.bytesPerRow + x] = gamma[luminance >> 8]
                    }
                }
            }
        }
        return mask
    }

    /// 彩色字形整个照搬 CoreText 画出来的颜色（预乘 BGRA）；没有加粗（轮廓不可用），切变仍然生效。
    static func colorMask(_ glyph: CGGlyph, face: FontFace, offset: Double, foreground: RGBA) -> GlyphMask? {
        guard let box = box(glyph, face: face, offset: offset) else { return nil }
        let mask = GlyphMask(format: .color, left: box.left, top: box.top, width: box.width, height: box.height)
        draw(glyph, face: face, box: box, offset: offset, into: mask.bytes, bitmapInfo: premultipliedBitmapInfo, foreground: foreground, smooth: false)
        return mask
    }
}
