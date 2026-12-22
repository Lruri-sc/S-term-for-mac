import Basics
import CoreGraphics
import CoreText

/// 合成粗体：轮廓外加一圈描边，横向 4 倍采样后用 Skia 的 LCD 滤波器压回灰度。
enum FauxBold {
    /// 描边宽度占字号的比例：小字相对更粗，9px 以下和 36px 以上不再变。
    static func strokeWidth(size: Double) -> Float {
        let size = Float(size)
        let (smallSize, largeSize): (Float, Float) = (9, 36)
        let (smallRatio, largeRatio): (Float, Float) = (1 / 24, 1 / 32)
        if size <= smallSize { return size * smallRatio }
        if size >= largeSize { return size * largeRatio }
        return size * (smallRatio + (largeRatio - smallRatio) * (size - smallSize) / (largeSize - smallSize))
    }

    /// 实际要画的轮廓：需要加粗的加粗，不需要的原样
    static func finalOutline(_ glyph: CGGlyph, face: FontFace) -> OutlinePath? {
        face.syntheticBold ? outline(glyph, face: face, offset: 0) : unhintedOutline(glyph, face: face)
    }

    /// 加粗后的轮廓，相对基线原点，y 向下。
    static func outline(_ glyph: CGGlyph, face: FontFace, offset: Float) -> OutlinePath? {
        guard var path = unhintedOutline(glyph, face: face) else { return nil }
        if offset != 0 { path = path.transformed(scale: SIMD2(1, 1), offset: SIMD2(offset, 0)) }
        return PathStroker.strokeAndFill(path, width: strokeWidth(size: face.pixelSize))
    }

    /// Skia 要的是横向放大 4 倍再缩回来的轮廓，免得字体提示把横向位置吸到整像素上。
    static func unhintedOutline(_ glyph: CGGlyph, face: FontFace) -> OutlinePath? {
        var matrix = GlyphRasterizer.textMatrix(face).concatenating(CGAffineTransform(scaleX: 4, y: 1))
        guard let path = CTFontCreatePathForGlyph(face.ctFont, glyph, &matrix) else { return nil }
        let outline = OutlinePath(path)
        return outline.isEmpty ? nil : outline.transformed(scale: SIMD2(0.25, 1), offset: .zero)
    }

    static func mask(_ glyph: CGGlyph, face: FontFace, offset: Float, level: Int) -> GlyphMask? {
        guard let path = outline(glyph, face: face, offset: offset), let bounds = path.controlBounds else { return nil }
        // 滤波器会把墨迹往两边各带出去一点，左右多留 1 像素
        let left = Int(bounds.min.x.rounded(.down)) - 1, right = Int(bounds.max.x.rounded(.up)) + 1
        let top = Int(bounds.min.y.rounded(.down)), bottom = Int(bounds.max.y.rounded(.up))
        let width = right - left, height = bottom - top
        guard width > 2, height > 0, width <= GlyphRasterizer.maximumSide, height <= GlyphRasterizer.maximumSide else { return nil }

        let sampleWidth = (width - 2) * 4
        let samples = CoverageScanner.coverage(of: path.transformed(scale: SIMD2(4, 1), offset: SIMD2(Float(-(left + 1) * 4), Float(-top))),
                                               width: sampleWidth, height: height)
        let mask = GlyphMask(format: .coverage, left: left, top: top, width: width, height: height)
        let out = mask.bytes.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                // 本像素的 4 个采样外加左右各一个像素的，共 12 个
                let first = (x - 2) * 4
                var sums = SIMD3<Int>.zero
                for i in max(0, -first)..<min(12, max(0, sampleWidth - first)) {
                    sums = sums &+ filter[i] &* Int(samples[y * sampleWidth + first + i])
                }
                let channels = SIMD3(min(sums.x >> 8, 255), min(sums.y >> 8, 255), min(sums.z >> 8, 255))
                out[y * mask.bytesPerRow + x] = TextGamma.tables[level * 256 + (channels.x + channels.y + channels.z) / 3]
            }
        }
        return mask
    }

    /// Skia pack4xHToMask 的 FIR 系数，每行是一个采样对 R / G / B 三个子像素的权重
    private static let filter: [SIMD3<Int>] = [
        SIMD3(0x03, 0x00, 0x00), SIMD3(0x0b, 0x02, 0x00), SIMD3(0x1c, 0x08, 0x01), SIMD3(0x33, 0x16, 0x05),
        SIMD3(0x40, 0x2b, 0x10), SIMD3(0x39, 0x3d, 0x24), SIMD3(0x24, 0x3d, 0x39), SIMD3(0x10, 0x2b, 0x40),
        SIMD3(0x05, 0x16, 0x33), SIMD3(0x01, 0x08, 0x1c), SIMD3(0x00, 0x02, 0x0b), SIMD3(0x00, 0x00, 0x03)
    ]
}
