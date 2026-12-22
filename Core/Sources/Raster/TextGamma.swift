import Basics
import CoreGraphics
import CoreText
import Foundation

/// Skia 在 macOS 上的文字浓淡修正：字形掩膜按前景色亮度分 8 档，各查各的表。
enum TextGamma {
    /// 前景色 → 0...7 档。每一步都先量化到 3 位再算，档位边界因此和直接算亮度不同。
    static func level(for color: RGBA) -> Int {
        func quantized(_ c: Int) -> Int {
            let base = (c >> 5) << 5
            return base | (base >> 3) | (base >> 6)
        }
        func channel(_ c: UInt8) -> Int {
            let c = quantized(Int(c))
            // 系统平滑过的字已经偏粗，Skia 把前景色压暗来抵消
            return quantized(FontSmoothing.current == .subpixel ? c * 3 / 4 : c / 2)
        }
        let luminance = (channel(color.r) * 54 + channel(color.g) * 183 + channel(color.b) * 19) >> 8
        return luminance >> 5
    }

    /// 8 张 256 项的表首尾相接
    static let tables: [UInt8] = (0..<8).flatMap { level -> [UInt8] in
        guard FontSmoothing.current != .none else { return (0...255).map { UInt8($0) } }
        let base = level << 5
        return table(luminance: base | (base >> 3) | (base >> 6))
    }

    /// 假定背景是前景的反色，在线性光里混合，再换算回 sRGB 数值上该用的覆盖率。
    private static func table(luminance: Int) -> [UInt8] {
        func toLinear(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4) }
        func fromLinear(_ v: Float) -> Float { v <= 0.0031308 ? v * 12.92 : 1.055 * powf(v, 1 / 2.4) - 0.055 }
        let foreground = Float(luminance) / 255
        let background = 1 - foreground
        if abs(foreground - background) < 1.0 / 256 { return (0...255).map { UInt8($0) } }
        let (linearForeground, linearBackground) = (toLinear(foreground), toLinear(background))
        return (0...255).map { i in
            let a = Float(i) / 255
            let blended = fromLinear(linearForeground * a + linearBackground * (1 - a))
            let coverage = (blended - background) / (foreground - background)
            return UInt8(max(0, min(255, (coverage * 255).rounded())))
        }
    }
}

/// 系统的字体平滑（AppleFontSmoothing）此刻是什么效果：画一个字比出来，和 Skia 的探测办法一样。
enum FontSmoothing {
    case none, grayscale, subpixel

    static let current: FontSmoothing = {
        let size = 32
        func draw(smooth: Bool) -> [UInt32] {
            var pixels = [UInt32](repeating: 0, count: size * size)
            pixels.withUnsafeMutableBytes { buffer in
                guard let context = CGContext(data: buffer.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: GlyphRasterizer.opaqueBitmapInfo) else { return }
                context.setShouldAntialias(true)
                context.setShouldSmoothFonts(smooth)
                context.setFillColor(gray: 1, alpha: 1)
                let font = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
                var character: UniChar = 0x53
                var glyph: CGGlyph = 0
                CTFontGetGlyphsForCharacters(font, &character, &glyph, 1)
                var origin = CGPoint(x: 6, y: 6)
                CTFontDrawGlyphs(font, &glyph, &origin, 1, context)
            }
            return pixels
        }
        let smooth = draw(smooth: true)
        if smooth.contains(where: { ($0 >> 16) & 255 != ($0 >> 8) & 255 || ($0 >> 16) & 255 != $0 & 255 }) { return .subpixel }
        return smooth == draw(smooth: false) ? .none : .grayscale
    }()
}
