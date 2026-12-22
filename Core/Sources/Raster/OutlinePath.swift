import CoreGraphics
import simd

/// 单精度轮廓，y 向下。用 Float 而不是 CGFloat：描边和光栅化的取舍都要和 Skia 落在同一位上。
struct OutlinePath {
    enum Verb: UInt8 { case move, line, quad, cubic, close }
    typealias Point = SIMD2<Float>

    private(set) var verbs: [Verb] = []
    private(set) var points: [Point] = []
    private var contourStart = Point.zero
    private var needsMove = true

    var isEmpty: Bool { verbs.isEmpty }
    var lastPoint: Point? { points.last }

    init() {}

    /// 字形轮廓（CG 是 y 向上）。零长度的段和没画过东西的 moveTo 都不进路径。
    init(_ path: CGPath) {
        var started = false
        var current = CGPoint.zero
        func flip(_ p: CGPoint) -> Point { Point(Float(p.x), -Float(p.y)) }
        var result = OutlinePath()
        func begin() {
            if !started { started = true; result.move(to: flip(current)) }
        }
        path.applyWithBlock { element in
            let p = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                started = false
                current = p[0]
            case .addLineToPoint where current != p[0]:
                begin()
                current = p[0]
                result.line(to: flip(p[0]))
            case .addQuadCurveToPoint where current != p[0] || current != p[1]:
                begin()
                current = p[1]
                result.quad(flip(p[0]), flip(p[1]))
            case .addCurveToPoint where current != p[0] || current != p[1] || current != p[2]:
                begin()
                current = p[2]
                result.cubic(flip(p[0]), flip(p[1]), flip(p[2]))
            case .closeSubpath where started:
                result.close()
            default:
                break
            }
        }
        self = result
    }

    mutating func move(to p: Point) {
        verbs.append(.move)
        points.append(p)
        contourStart = p
        needsMove = false
    }

    private mutating func ensureMove() {
        if needsMove { move(to: contourStart) }
    }

    mutating func line(to p: Point) {
        ensureMove()
        verbs.append(.line)
        points.append(p)
    }

    mutating func quad(_ c: Point, _ p: Point) {
        ensureMove()
        verbs.append(.quad)
        points.append(c)
        points.append(p)
    }

    mutating func cubic(_ c1: Point, _ c2: Point, _ p: Point) {
        ensureMove()
        verbs.append(.cubic)
        points.append(c1)
        points.append(c2)
        points.append(p)
    }

    mutating func close() {
        if let last = verbs.last, last != .close { verbs.append(.close) }
        needsMove = true
    }

    mutating func setLastPoint(_ p: Point) {
        if points.isEmpty { move(to: p) } else { points[points.count - 1] = p }
    }

    mutating func removeAll() {
        self = OutlinePath()
    }

    mutating func append(_ other: OutlinePath) {
        verbs += other.verbs
        points += other.points
        contourStart = other.contourStart
        needsMove = other.needsMove
    }

    /// 从当前点接着往回走一遍 `other` 的最后一个轮廓（描边的内侧要倒着接回来）。
    mutating func appendReversedLastContour(of other: OutlinePath) {
        var i = other.points.count - 1
        for verb in other.verbs.reversed() {
            switch verb {
            case .move: return
            case .line: i -= 1; line(to: other.points[i])
            case .quad: i -= 2; quad(other.points[i + 1], other.points[i])
            case .cubic: i -= 3; cubic(other.points[i + 2], other.points[i + 1], other.points[i])
            case .close: break
            }
        }
    }

    /// 整条路径倒序加进来：每个轮廓的环绕方向翻转。
    mutating func appendReversed(_ other: OutlinePath) {
        var i = other.points.count
        var needsStart = true
        var needsClose = false
        for verb in other.verbs.reversed() {
            if needsStart {
                i -= 1
                move(to: other.points[i])
                needsStart = false
            }
            switch verb {
            case .move:
                if needsClose { close(); needsClose = false }
                needsStart = true
            case .line: i -= 1; line(to: other.points[i])
            case .quad: i -= 2; quad(other.points[i + 1], other.points[i])
            case .cubic: i -= 3; cubic(other.points[i + 2], other.points[i + 1], other.points[i])
            case .close: needsClose = true
            }
        }
    }

    func transformed(scale: Point, offset: Point) -> OutlinePath {
        var result = self
        for i in result.points.indices { result.points[i] = result.points[i] * scale + offset }
        return result
    }

    /// 控制点的外接框（不是曲线的紧外接框），Skia 定掩膜尺寸用的就是它。
    var controlBounds: (min: Point, max: Point)? {
        guard var lo = points.first else { return nil }
        var hi = lo
        for p in points {
            lo = simd_min(lo, p)
            hi = simd_max(hi, p)
        }
        guard lo.x.isFinite, lo.y.isFinite, hi.x.isFinite, hi.y.isFinite else { return nil }
        return (lo, hi)
    }

    /// 只有一个闭合的轴对齐四边形时给出它（'-'、'|'、'▮' 这类字形），描边和光栅化都有更简单的走法。
    var axisAlignedRect: (min: Point, max: Point)? {
        guard verbs.count >= 5, verbs.count <= 6, verbs.first == .move, verbs.last == .close,
              !verbs.dropFirst().dropLast().contains(where: { $0 != .line }) else { return nil }
        var corners = points
        if corners.count == 5 {
            guard corners[4] == corners[0] else { return nil }
            corners.removeLast()
        }
        guard corners.count == 4 else { return nil }
        let (a, b, c, d) = (corners[0], corners[1], corners[2], corners[3])
        let horizontalFirst = a.y == b.y && b.x == c.x && c.y == d.y && d.x == a.x
        let verticalFirst = a.x == b.x && b.y == c.y && c.x == d.x && d.y == a.y
        guard horizontalFirst || verticalFirst, a.x != c.x, a.y != c.y else { return nil }
        return (simd_min(a, c), simd_max(a, c))
    }

    /// 逐段给出控制点（2～4 个，含起点）；没回到起点就闭合的轮廓补一条直线。
    func forEachSegment(_ body: ([Point]) -> Void) {
        var i = 0
        var start = Point.zero
        for verb in verbs {
            let count: Int
            switch verb {
            case .move:
                start = points[i]
                i += 1
                continue
            case .close:
                if points[i - 1] != start { body([points[i - 1], start]) }
                continue
            case .line: count = 1
            case .quad: count = 2
            case .cubic: count = 3
            }
            body(Array(points[(i - 1)..<(i + count)]))
            i += count
        }
    }

    /// 每个轮廓在 `points` 里的范围。
    private var contourRanges: [Range<Int>] {
        var starts: [Int] = []
        var i = 0
        for verb in verbs {
            switch verb {
            case .move: starts.append(i); i += 1
            case .line: i += 1
            case .quad: i += 2
            case .cubic: i += 3
            case .close: break
            }
        }
        return zip(starts, starts.dropFirst() + [points.count]).map { $0..<$1 }
    }

    /// 最靠下那个轮廓的走向；加粗时要靠它把原轮廓和描边的环绕方向凑一致。
    var isCounterClockwise: Bool {
        guard var lowest = controlBounds?.min.y else { return false }
        var direction: Float = 0
        for range in contourRanges where range.count >= 3 {
            let contour = Array(points[range])
            var index = 0
            for i in contour.indices where contour[i].y > contour[index].y { index = i }
            guard contour[index].y >= lowest else { continue }
            let cross = OutlinePath.turn(contour, at: index)
            if cross != 0 {
                lowest = contour[index].y
                direction = cross
            }
        }
        return direction < 0
    }

    private static func turn(_ pts: [Point], at index: Int) -> Float {
        let n = pts.count
        if pts[(index + 1) % n].y == pts[index].y {
            var lo = index, hi = index
            var i = index + 1
            while i < n, pts[i].y == pts[index].y {
                if pts[i].x < pts[lo].x { lo = i } else if pts[i].x > pts[hi].x { hi = i }
                i += 1
            }
            if lo != hi { return Float(lo - hi) }
        }
        func differing(step: Int) -> Int {
            var i = index
            repeat { i = (i + step) % n } while i != index && pts[i] == pts[index]
            return i
        }
        let previous = differing(step: n - 1)
        guard previous != index else { return 0 }
        let next = differing(step: 1)
        let u = SIMD2<Double>(pts[index]) - SIMD2<Double>(pts[previous])
        let v = SIMD2<Double>(pts[next]) - SIMD2<Double>(pts[previous])
        let cross = Float(u.x * v.y - u.y * v.x)
        if cross == 0, pts[previous].y == pts[index].y, pts[next].y == pts[index].y {
            return pts[index].x - pts[next].x
        }
        return cross
    }
}
