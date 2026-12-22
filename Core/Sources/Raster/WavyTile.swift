import Foundation
import simd

/// 波浪线的一个周期。Blink 把它画成一张小图，再横向重复铺满整条线。
struct WavyTile {
    let width: Int
    let height: Int
    /// 小图上边相对线位置的偏移
    let top: Int
    private let grid: SampleGrid

    /// 正文里通常只有一种字号，记住上一张就够（Blink 也是这样）
    private static var last: (thickness: Double, tile: WavyTile)?

    static func tile(thickness: Double) -> WavyTile {
        if let last, last.thickness == thickness { return last.tile }
        let tile = WavyTile(thickness: Float(thickness))
        last = (thickness, tile)
        return tile
    }

    /// (column, row) 处 4 个采样点里有几个落在线上
    @inline(__always) func samples(_ column: Int, _ row: Int) -> Int { grid.count(column, row + top) }

    private init(thickness: Float) {
        // 波长、振幅取半像素的整数倍，线条边缘才清楚
        let wavelength = 1 + 2 * (2 * thickness + 0.5).rounded()
        let control = 0.5 + (3 * thickness + 0.5).rounded()
        // 三次曲线 y = 3·control·t(1−t)(1−2t) 的极值，再往外半个线宽
        let reach = control * Float(3).squareRoot() / 6 + thickness / 2
        top = Int((0.5 - reach).rounded(.down))
        height = Int((0.5 + reach).rounded(.up)) - top
        width = Int(wavelength)
        var grid = SampleGrid(area: PixelRect(x: 0, y: top, width: width, height: height))
        // 左右各多画一个周期，接缝处的线头才完整
        for cycle in -1...1 {
            let x = Float(cycle) * wavelength
            let p = [SIMD2(x, 0.5), SIMD2(x + wavelength / 2, 0.5 + control), SIMD2(x + wavelength / 2, 0.5 - control), SIMD2(x + wavelength, 0.5)]
            // 曲线正中是拐点，GPU 描边只认单向弯的曲线，从那里切开
            let ab = (p[0] + p[1]) / 2, bc = (p[1] + p[2]) / 2, cd = (p[2] + p[3]) / 2
            let abc = (ab + bc) / 2, bcd = (bc + cd) / 2, middle = (abc + bcd) / 2
            for curve in [[p[0], ab, abc, middle], [middle, bcd, cd, p[3]]] {
                let edges = CurveStroke(curve, radius: thickness / 2).edges
                for (a, b) in zip(edges, edges.dropFirst()) {
                    grid.fillConvex([a.0, a.1, b.0])
                    grid.fillConvex([a.1, b.0, b.1])
                }
            }
        }
        self.grid = grid
    }
}

/// 照 Skia 的 GPU 细分描边（tessellate_stroked_curve）：曲线按参数等分和按转角等分两套切点合在一起，
/// 每个切点拉出一条垂直于切线的边，相邻两条边之间是两个三角形。
private struct CurveStroke {
    typealias Point = SIMD2<Float>
    private(set) var edges: [(Point, Point)] = []

    init(_ p: [Point], radius: Float) {
        let tangent0 = simd_normalize(p[1] - p[0]), tangent1 = simd_normalize(p[3] - p[2])
        let bend = max(simd_length(p[0] - 2 * p[1] + p[2]), simd_length(p[1] - 2 * p[2] + p[3]))
        let parametric = max((3 * bend).squareRoot().rounded(.up), 1)
        var rotation = acosf(max(-1, min(1, simd_dot(tangent0, tangent1))))
        if CurveStroke.cross(p[2] - p[0], p[3] - p[1]) < 0 { rotation = -rotation }
        let radial = max((abs(rotation) * CurveStroke.segmentsPerRadian(radius: radius)).rounded(.up), 1)
        let step = rotation / radial

        let c = p[1] - p[0], e = p[2] - p[1], b = e - c, a = p[3] - p[0] - 3 * e
        let startAngle = tangent0.y >= 0 ? acosf(tangent0.x) : -acosf(tangent0.x)
        let last = Int(parametric + radial) - 1
        for id in 0...last {
            var point = id == 0 ? p[0] : p[3], tangent = id == 0 ? tangent0 : tangent1
            if id > 0 && id < last {
                // 前 id 个切点里有几个是按参数分的：看走到那里时转过的角度够不够
                var passed: Float = 0
                var jump: Float = 32
                while jump >= 1 {
                    let test = passed + jump
                    if test <= min(parametric - 1, Float(id)) {
                        let direction = simd_normalize((a * test + b * (2 * parametric)) * test + c * (parametric * parametric))
                        let allowed = min(Float(1 + id) * abs(step) - test * abs(step), .pi)
                        if simd_dot(direction, tangent0) >= cosf(allowed) { passed = test }
                    }
                    jump /= 2
                }
                let turned = Float(id) - passed
                let angle = turned * step + startAngle
                tangent = Point(cosf(angle), sinf(angle))
                let radialT = turned == 0 ? 0 : CurveStroke.parameter(whereTangentIs: tangent, a, b, c)
                let t = max(passed / parametric, radialT)
                let ab = simd_mix(p[0], p[1], Point(repeating: t)), bc = simd_mix(p[1], p[2], Point(repeating: t)), cd = simd_mix(p[2], p[3], Point(repeating: t))
                let abc = simd_mix(ab, bc, Point(repeating: t)), bcd = simd_mix(bc, cd, Point(repeating: t))
                point = simd_mix(abc, bcd, Point(repeating: t))
                if t != radialT { tangent = simd_normalize(bcd - abc) }
            }
            let offset = Point(tangent.y, -tangent.x) * radius
            edges.append((point + offset, point - offset))
        }
    }

    /// 弧线分段的密度，弦高误差不超过 1/4 像素
    static func segmentsPerRadian(radius: Float) -> Float {
        0.5 / acosf(max(1 - 0.25 / radius, -1))
    }

    private static func parameter(whereTangentIs tangent: Point, _ a: Point, _ b: Point, _ c: Point) -> Float {
        let normal = Point(-tangent.y, tangent.x)
        let (qa, qb, qc) = (simd_dot(normal, a), simd_dot(normal, b), simd_dot(normal, c))
        var q = max(qb * qb - qa * qc, 0).squareRoot()
        if qb > 0 { q = -q }
        q -= qb
        let half = -0.5 * q * qa
        let (n, d) = abs(q * q + half) < abs(qa * qc + half) ? (q, qa) : (qc, q)
        return d == 0 ? 0 : max(0, min(1, n / d))
    }

    private static func cross(_ u: Point, _ v: Point) -> Float { u.x * v.y - u.y * v.x }
}

extension WavyTile {
    /// 点线的一个圆点，GPU 画成多边形
    static func dot(center: SIMD2<Float>, radius: Float) -> [SIMD2<Float>] {
        let halves = Int(max((.pi * CurveStroke.segmentsPerRadian(radius: radius)).rounded(.up), 1))
        return (0..<(halves * 2)).map { i in
            let angle = Float(i) * .pi / Float(halves)
            return center + radius * SIMD2(sinf(angle), -cosf(angle))
        }
    }
}
