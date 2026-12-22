import Basics
import CoreGraphics
import Foundation

/// `text-decoration-skip-ink: auto`：下划线碰到字形下伸的笔画时要让开的那几段。
/// 照 Skia 的 SkTextBlob::getIntercepts：每个字形只算一段，从笔画最左到最右。
final class InkGaps {
    private struct Key: Hashable {
        let glyph: CGGlyph
        let top: Double, bottom: Double
    }

    /// 横线扫过的高度换算到 64 px 字号上再求交，同一个字形在各处的结果才能共用
    private static let referenceSize = 64.0

    private final class Face {
        let face: FontFace
        var spans: [Key: ClosedRange<Double>?] = [:]
        init(_ face: FontFace) {
            self.face = GlyphRasterizer.exactCopy(of: face, size: InkGaps.referenceSize)
        }
    }

    private var faces: [UInt32: Face] = [:]

    func removeAll() { faces.removeAll() }

    /// 高度在 [top, bottom] 之间（相对基线，y 向下）的墨迹横向占了哪些范围，相对整串原点
    func spans(in run: GlyphRun, top: Double, bottom: Double) -> [ClosedRange<Double>] {
        // 彩色字形没有轮廓，线直接穿过去
        guard !run.face.hasColorGlyphs else { return [] }
        let face = faces[run.face.id] ?? Face(run.face)
        faces[run.face.id] = face
        let scale = run.face.pixelSize / InkGaps.referenceSize
        return run.glyphs.compactMap { placed in
            let key = Key(glyph: placed.glyph, top: (top - placed.y) / scale, bottom: (bottom - placed.y) / scale)
            let span: ClosedRange<Double>?
            if let known = face.spans[key] {
                span = known
            } else {
                span = InkGaps.span(of: placed.glyph, face: face.face, top: key.top, bottom: key.bottom)
                face.spans[key] = .some(span)
            }
            return span.map { ($0.lowerBound * scale + placed.x)...($0.upperBound * scale + placed.x) }
        }
    }

    private static func span(of glyph: CGGlyph, face: FontFace, top: Double, bottom: Double) -> ClosedRange<Double>? {
        guard let outline = FauxBold.finalOutline(glyph, face: face), let bounds = outline.controlBounds, Double(bounds.max.y) >= top, bottom >= Double(bounds.min.y) else { return nil }
        var (left, right) = (Double.infinity, -Double.infinity)
        func add(_ x: Double) { left = min(left, x); right = max(right, x) }
        outline.forEachSegment { segment in
            let points = segment.map { SIMD2<Double>($0) }
            let ys = points.map(\.y)
            guard top <= ys.max()!, ys.min()! <= bottom else { return }
            for y in [top, bottom] {
                for t in crossings(ys, at: y) { add(value(points.map(\.x), at: t)) }
            }
            for p in points where top < p.y && p.y < bottom { add(p.x) }
        }
        return left < right ? left...right : nil
    }

    /// 贝塞尔曲线（1～3 次）的纵坐标等于 y 时的参数
    private static func crossings(_ ys: [Double], at y: Double) -> [Double] {
        let p = ys.map { $0 - y }
        let roots: [Double]
        switch p.count {
        case 2: return p[0] == p[1] ? [] : [-p[0] / (p[1] - p[0])].filter { $0 >= 0 && $0 < 1 }
        case 3: roots = quadraticRoots(p[0] - 2 * p[1] + p[2], 2 * (p[1] - p[0]), p[0])
        default: roots = cubicRoots(p[3] - 3 * p[2] + 3 * p[1] - p[0], 3 * (p[2] - 2 * p[1] + p[0]), 3 * (p[1] - p[0]), p[0])
        }
        return roots.filter { $0 >= 0 && $0 <= 1 }
    }

    private static func value(_ p: [Double], at t: Double) -> Double {
        var p = p
        while p.count > 1 { p = zip(p, p.dropFirst()).map { $0 + ($1 - $0) * t } }
        return p[0]
    }

    private static func quadraticRoots(_ a: Double, _ b: Double, _ c: Double) -> [Double] {
        if abs(a) < 1e-9 { return b == 0 ? [] : [-c / b] }
        let discriminant = b * b - 4 * a * c
        guard discriminant >= 0 else { return [] }
        let q = -0.5 * (b + (b < 0 ? -1 : 1) * discriminant.squareRoot())
        return q == 0 ? [0] : [q / a, c / q]
    }

    private static func cubicRoots(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> [Double] {
        if abs(a) < 1e-9 { return quadraticRoots(b, c, d) }
        let (b, c, d) = (b / a, c / a, d / a)
        let q = (b * b - 3 * c) / 9, r = (2 * b * b * b - 9 * b * c + 27 * d) / 54
        if r * r < q * q * q {
            let angle = acos(max(-1, min(1, r / (q * q * q).squareRoot())))
            return (0..<3).map { -2 * q.squareRoot() * cos((angle + 2 * .pi * Double($0)) / 3) - b / 3 }
        }
        let s = -(r < 0 ? -1.0 : 1.0) * cbrt(abs(r) + max(0, r * r - q * q * q).squareRoot())
        return [s + (s == 0 ? 0 : q / s) - b / 3]
    }
}
