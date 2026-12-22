import simd

/// 描边和扫描共用的曲线计算。全部单精度，运算顺序照 Skia，不要"化简"。
enum CurveMath {
    /// n / d 落在 (0, 1) 里才算数。
    static func unitRatio(_ n: Float, _ d: Float) -> Float? {
        let (n, d) = n < 0 ? (-n, -d) : (n, d)
        guard d != 0, n != 0, n < d else { return nil }
        let r = n / d
        return r.isNaN || r == 0 ? nil : r
    }

    /// At² + Bt + C = 0 落在 (0, 1) 里的根，从小到大、不重复。
    static func unitRoots(_ a: Float, _ b: Float, _ c: Float) -> [Float] {
        if a == 0 { return unitRatio(-c, b).map { [$0] } ?? [] }
        let discriminant = Double(b) * Double(b) - 4 * Double(a) * Double(c)
        guard discriminant >= 0 else { return [] }
        let root = Float(discriminant.squareRoot())
        guard root.isFinite else { return [] }
        let q = b < 0 ? -(b - root) / 2 : -(b + root) / 2
        let roots = [unitRatio(q, a), unitRatio(c, q)].compactMap { $0 }.sorted()
        return roots.count == 2 && roots[0] == roots[1] ? [roots[0]] : roots
    }

    /// 在 y 的极值处切开，每段 y 单调；切点两侧的控制点压到和切点同高。
    static func monotonicQuads(_ p: [SIMD2<Float>]) -> [[SIMD2<Float>]] {
        let (a, b, c) = (p[0].y, p[1].y, p[2].y)
        let ab = a - b
        let bc = ab < 0 ? -(b - c) : b - c
        guard ab == 0 || bc < 0 else { return [p] }
        guard let t = unitRatio(a - b, a - b - b + c) else {
            return [[p[0], SIMD2(p[1].x, abs(a - b) < abs(b - c) ? a : c), p[2]]]
        }
        let p01 = p[0] + (p[1] - p[0]) * t, p12 = p[1] + (p[2] - p[1]) * t
        let middle = p01 + (p12 - p01) * t
        return [[p[0], SIMD2(p01.x, middle.y), middle], [middle, SIMD2(p12.x, middle.y), p[2]]]
    }

    static func monotonicCubics(_ p: [SIMD2<Float>]) -> [[SIMD2<Float>]] {
        let a = p[3].y - p[0].y + 3 * (p[1].y - p[2].y), b = 2 * (p[0].y - p[1].y - p[1].y + p[2].y), c = p[1].y - p[0].y
        let roots = unitRoots(a, b, c)
        guard let first = roots.first else { return [p] }
        func split(_ t: Float) -> (ab: SIMD2<Float>, abc: SIMD2<Float>, middle: SIMD2<Float>, bcd: SIMD2<Float>, cd: SIMD2<Float>) {
            let ab = (p[1] - p[0]) * t + p[0], bc = (p[2] - p[1]) * t + p[1], cd = (p[3] - p[2]) * t + p[2]
            let abc = (bc - ab) * t + ab, bcd = (cd - bc) * t + bc
            return (ab, abc, (bcd - abc) * t + abc, bcd, cd)
        }
        let s0 = split(first)
        let head = [p[0], s0.ab, SIMD2(s0.abc.x, s0.middle.y), s0.middle]
        guard roots.count == 2 else { return [head, [s0.middle, SIMD2(s0.bcd.x, s0.middle.y), s0.cd, p[3]]] }
        let s1 = split(roots[1])
        let c1 = (s0.bcd - s0.abc) * roots[1] + s0.abc, c2 = (s1.bcd - s1.abc) * first + s1.abc
        return [head,
                [s0.middle, SIMD2(c1.x, s0.middle.y), SIMD2(c2.x, s1.middle.y), s1.middle],
                [s1.middle, SIMD2(s1.bcd.x, s1.middle.y), s1.cd, p[3]]]
    }
}
