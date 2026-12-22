import Basics
import CoreGraphics
import simd

/// 特大号的字。Skia 的掩膜图集放不下边长超过 256 像素的字形，改成直接画轮廓，每像素取 4 个采样点。
enum LargeGlyph {
    /// 字号到了这么大，所有字形都画轮廓
    static let pixelSize = 256.0
    /// 字号没到、单个字形的掩膜超过这么大时，也画轮廓
    static let maskSide = 256

    /// Skia 总是取 64 px 的轮廓，再放大到要的字号
    private static let referenceSize = 64.0

    /// 被 0...4 个采样点盖住时的覆盖率。画轮廓不做浓淡修正
    private static let coverages: [UInt8] = [0, 64, 128, 191, 255]

    /// `offset` 是原点在像素里的横向位置
    static func mask(_ glyph: CGGlyph, face: FontFace, offset: Double) -> GlyphMask? {
        let reference = GlyphRasterizer.exactCopy(of: face, size: referenceSize)
        guard let outline = FauxBold.finalOutline(glyph, face: reference) else { return nil }
        let edges = edges(of: outline, scale: Float(face.pixelSize / referenceSize), offset: SIMD2(Float(offset), 0))
        guard var low = edges.first?.0 else { return nil }
        var high = low
        for (_, end) in edges { (low, high) = (simd_min(low, end), simd_max(high, end)) }
        let area = PixelRect(left: Int(low.x.rounded(.down)), top: Int(low.y.rounded(.down)), right: Int(high.x.rounded(.up)), bottom: Int(high.y.rounded(.up)))
        guard !area.isEmpty, max(area.width, area.height) <= GlyphRasterizer.maximumSide else { return nil }

        var grid = SampleGrid(area: area)
        grid.fill(edges)
        let mask = GlyphMask(format: .coverage, left: area.x, top: area.y, width: area.width, height: area.height)
        let out = mask.bytes.assumingMemoryBound(to: UInt8.self)
        for (i, bits) in grid.bits.enumerated() { out[i] = coverages[bits.nonzeroBitCount] }
        return mask
    }

    /// 把轮廓拆成首尾相接的线段。曲线照 Skia 的 GPU 细分（tessellate_filled_curve）等分成 2 的幂段
    private static func edges(of outline: OutlinePath, scale: Float, offset: SIMD2<Float>) -> [(SIMD2<Float>, SIMD2<Float>)] {
        var edges: [(SIMD2<Float>, SIMD2<Float>)] = []
        outline.forEachSegment { segment in
            let first = segment[0], last = segment[segment.count - 1]
            var start = first * scale + offset
            func add(_ p: SIMD2<Float>) {
                let end = p * scale + offset
                edges.append((start, end))
                start = end
            }
            guard segment.count > 2 else { return add(last) }
            // 二次曲线先升成三次的
            let p1 = segment.count == 4 ? segment[1] : simd_mix(first, segment[1], SIMD2(repeating: 2 / 3))
            let p2 = segment.count == 4 ? segment[2] : simd_mix(last, segment[1], SIMD2(repeating: 2 / 3))
            let bend = scale * max(simd_length(first - 2 * p1 + p2), simd_length(p1 - 2 * p2 + last))
            // 折线离曲线不超过 1/4 像素，最多 32 段
            let count = 1 << min(5, Int(log2f(max((3 * bend).squareRoot(), 1)).rounded(.up)))
            for i in 1..<count {
                let t = SIMD2(repeating: Float(i) / Float(count))
                let ab = simd_mix(first, p1, t), bc = simd_mix(p1, p2, t), cd = simd_mix(p2, last, t)
                add(simd_mix(simd_mix(ab, bc, t), simd_mix(bc, cd, t), t))
            }
            add(last)
        }
        return edges
    }
}
