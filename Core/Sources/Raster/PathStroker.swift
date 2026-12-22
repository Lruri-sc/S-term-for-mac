import simd

/// 把轮廓描成给定宽度的边（斜接、封闭轮廓），照 Skia 的 SkPathStroker：
/// 用二次曲线逼近平行线，分段规则和误差都要一样，粗体的边缘才能逐像素对上。
struct PathStroker {
    private typealias Point = SIMD2<Float>

    private enum Side: Float { case outer = 1, inner = -1 }
    private enum Fit { case split, line, quad }
    fileprivate enum Shape { case point, line, curve, foldedLine([SIMD2<Float>]) }
    private enum Join { case miter, round }

    private struct Segment {
        var start = Point.zero, control = Point.zero, end = Point.zero
        var startTangent = Point.zero, endTangent = Point.zero
        var t0: Float, tMid: Float, t1: Float
        var hasStart = false, hasEnd = false
        var tangentsOppose = false

        init(_ t0: Float, _ t1: Float) {
            self.t0 = t0
            self.t1 = t1
            tMid = (t0 + t1) * 0.5
        }

        var canSplit: Bool { t0 < tMid && tMid < t1 }

        var firstHalf: Segment {
            var s = Segment(t0, tMid)
            s.start = start
            s.startTangent = startTangent
            s.hasStart = true
            return s
        }

        var secondHalf: Segment {
            var s = Segment(tMid, t1)
            s.end = end
            s.endTangent = endTangent
            s.hasEnd = true
            return s
        }
    }

    private let radius: Float
    private static let inverseMiterLimit: Float = 1 / 4
    /// 允许的逼近误差（像素）
    private static let tolerance: Float = 0.25
    private static let nearlyZero: Float = 1 / 4096

    private var outer = OutlinePath()
    private var inner = OutlinePath()
    private var cusps = OutlinePath()
    private var firstNormal = Point.zero, firstUnitNormal = Point.zero
    private var previousNormal = Point.zero, previousUnitNormal = Point.zero
    private var firstPoint = Point.zero, previousPoint = Point.zero
    private var segmentCount = -1
    private var previousIsLine = false
    private var depth = 0
    private var foundTangents = false
    private var side = Side.outer

    /// 描边 + 原轮廓，非零环绕填充后就是加粗的字形。
    static func strokeAndFill(_ path: OutlinePath, width: Float) -> OutlinePath {
        let radius = width / 2
        guard radius > 0 else { return path }
        if let rect = path.axisAlignedRect {
            let lo = rect.min - radius, hi = rect.max + radius
            var result = OutlinePath()
            result.move(to: lo)
            result.line(to: Point(hi.x, lo.y))
            result.line(to: hi)
            result.line(to: Point(lo.x, hi.y))
            result.close()
            return result
        }
        var stroker = PathStroker(radius: radius)
        stroker.stroke(path)
        var result = stroker.outer
        if path.isCounterClockwise { result.appendReversed(path) } else { result.append(path) }
        return result
    }

    private init(radius: Float) { self.radius = radius }

    private mutating func stroke(_ path: OutlinePath) {
        var lastIsLine = false
        var contourStart = Point.zero
        var i = 0
        for verb in path.verbs {
            switch verb {
            case .move:
                contourStart = path.points[i]
                move(to: contourStart)
                i += 1
            case .line:
                line(to: path.points[i])
                lastIsLine = true
                i += 1
            case .quad:
                quad(path.points[i], path.points[i + 1])
                lastIsLine = false
                i += 2
            case .cubic:
                cubic(path.points[i], path.points[i + 1], path.points[i + 2])
                lastIsLine = false
                i += 3
            case .close:
                if path.points[i - 1] != contourStart {
                    line(to: contourStart)
                    lastIsLine = true
                }
                finishContour(closed: true, currentIsLine: lastIsLine)
            }
        }
        finishContour(closed: false, currentIsLine: lastIsLine)
    }

    // MARK: 轮廓的起止

    private mutating func move(to p: Point) {
        if segmentCount > 0 { finishContour(closed: false, currentIsLine: false) }
        segmentCount = 0
        firstPoint = p
        previousPoint = p
    }

    private mutating func finishContour(closed: Bool, currentIsLine: Bool) {
        if segmentCount > 0 {
            if closed {
                join(.miter, to: firstUnitNormal, currentIsLine: currentIsLine)
                outer.close()
                if let last = inner.lastPoint {
                    outer.move(to: last)
                    outer.appendReversedLastContour(of: inner)
                    outer.close()
                }
            } else if let last = inner.lastPoint {
                outer.line(to: last)
                outer.appendReversedLastContour(of: inner)
                outer.line(to: firstPoint + firstNormal)
                outer.close()
            }
            if !cusps.isEmpty {
                outer.append(cusps)
                cusps.removeAll()
            }
        }
        inner.removeAll()
        segmentCount = -1
    }

    /// 起一段新的：定法线、和上一段接上。方向定不出来（零长度）时返回 nil。
    private mutating func beginSegment(toward p: Point, isLine: Bool, join kind: Join = .miter) -> (normal: Point, unit: Point)? {
        guard let unit = PathStroker.unitNormal(p - previousPoint) else { return nil }
        let normal = unit * radius
        if segmentCount == 0 {
            firstNormal = normal
            firstUnitNormal = unit
            outer.move(to: previousPoint + normal)
            inner.move(to: previousPoint - normal)
        } else {
            join(kind, to: unit, currentIsLine: isLine)
        }
        previousIsLine = isLine
        return (normal, unit)
    }

    private mutating func endSegment(at p: Point, normal: Point, unit: Point) {
        previousPoint = p
        previousUnitNormal = unit
        previousNormal = normal
        segmentCount += 1
    }

    // MARK: 直线与曲线

    private mutating func line(to p: Point, join kind: Join = .miter) {
        let delta = simd_abs(previousPoint - p)
        let teeny = PathStroker.nearlyZero * PathStroker.tolerance
        if delta.x <= teeny && delta.y <= teeny { return }
        guard let (normal, unit) = beginSegment(toward: p, isLine: true, join: kind) else { return }
        outer.line(to: p + normal)
        inner.line(to: p - normal)
        endSegment(at: p, normal: normal, unit: unit)
    }

    private mutating func quad(_ c: Point, _ p: Point) {
        let curve = Quad(previousPoint, c, p)
        switch curve.shape {
        case .point, .line:
            line(to: p)
        case .foldedLine(let folds):
            line(to: folds[0])
            line(to: p, join: .round)
        case .curve:
            guard let first = beginSegment(toward: c, isLine: false) else { return line(to: p) }
            for s in [Side.outer, .inner] {
                side = s
                var segment = Segment(0, 1)
                strokeQuad(curve, &segment)
            }
            let unit = PathStroker.unitNormal(p - c) ?? first.unit
            endSegment(at: p, normal: unit * radius, unit: unit)
        }
    }

    private mutating func cubic(_ c1: Point, _ c2: Point, _ p: Point) {
        let curve = Cubic(previousPoint, c1, c2, p)
        switch curve.shape {
        case .point, .line:
            line(to: p)
        case .foldedLine(let folds):
            line(to: folds[0])
            for fold in folds.dropFirst() { line(to: fold, join: .round) }
            line(to: p, join: .round)
        case .curve:
            let toward = PathStroker.isDegenerate(c1 - previousPoint) ? c2 : c1
            guard let first = beginSegment(toward: toward, isLine: false) else { return line(to: p) }
            var t: Float = 0
            for next in curve.inflections + [1] {
                for s in [Side.outer, .inner] {
                    side = s
                    foundTangents = false
                    var segment = Segment(t, next)
                    strokeCubic(curve, &segment)
                }
                t = next
            }
            if let cusp = curve.cusp { addCircle(at: curve.point(cusp)) }
            let unit = curve.endTangent.flatMap(PathStroker.unitNormal) ?? first.unit
            endSegment(at: p, normal: unit * radius, unit: unit)
        }
    }

    private mutating func strokeQuad(_ curve: Quad, _ segment: inout Segment) {
        if !segment.hasStart {
            (segment.start, segment.startTangent) = offsetPoint(curve.point(segment.t0), curve.tangent(segment.t0))
            segment.hasStart = true
        }
        if !segment.hasEnd {
            (segment.end, segment.endTangent) = offsetPoint(curve.point(segment.t1), curve.tangent(segment.t1))
            segment.hasEnd = true
        }
        var fit = intersectTangents(&segment, placeControl: true)
        if fit == .quad {
            let (target, _) = offsetPoint(curve.point(segment.tMid), curve.tangent(segment.tMid))
            fit = closeness(segment, target: target, origin: curve.point(segment.tMid))
        }
        switch fit {
        case .quad: emitQuad(segment)
        case .line: emitLine(segment)
        case .split:
            depth += 1
            if depth > 33 { return emitLine(segment) }
            var half = segment.firstHalf
            strokeQuad(curve, &half)
            half = segment.secondHalf
            strokeQuad(curve, &half)
            depth -= 1
        }
    }

    @discardableResult
    private mutating func strokeCubic(_ curve: Cubic, _ segment: inout Segment) -> Bool {
        func placeEnds(_ segment: inout Segment) {
            if !segment.hasStart {
                (segment.start, segment.startTangent) = offsetPoint(curve.point(segment.t0), curve.tangent(segment.t0))
                segment.hasStart = true
            }
            if !segment.hasEnd {
                (segment.end, segment.endTangent) = offsetPoint(curve.point(segment.t1), curve.tangent(segment.t1))
                segment.hasEnd = true
            }
        }
        func middle(_ segment: Segment) -> Point { offsetPoint(curve.point(segment.tMid), curve.tangent(segment.tMid)).0 }

        if !foundTangents {
            placeEnds(&segment)
            let fit = intersectTangents(&segment, placeControl: false)
            if fit == .quad {
                foundTangents = true
            } else if fit == .line || PathStroker.isWithin(segment.start, segment.end, PathStroker.tolerance),
                      PathStroker.squaredDistance(middle(segment), toLineFrom: segment.start, to: segment.end) < PathStroker.tolerance * PathStroker.tolerance {
                emitLine(segment)
                return true
            }
        }
        if foundTangents {
            placeEnds(&segment)
            var fit = intersectTangents(&segment, placeControl: true)
            if fit == .quad { fit = closeness(segment, target: middle(segment), origin: curve.point(segment.tMid)) }
            if fit == .quad {
                emitQuad(segment)
                return true
            }
            if fit == .line && !segment.tangentsOppose {
                emitLine(segment)
                return true
            }
        }
        guard segment.end.x.isFinite, segment.end.y.isFinite else { return false }
        depth += 1
        if depth > (foundTangents ? 24 : 15) {
            emitLine(segment)
            return true
        }
        var half = segment.firstHalf
        if !half.canSplit {
            emitLine(segment)
            depth -= 1
            return true
        }
        guard strokeCubic(curve, &half) else { return false }
        half = segment.secondHalf
        if !half.canSplit {
            emitLine(segment)
            depth -= 1
            return true
        }
        guard strokeCubic(curve, &half) else { return false }
        depth -= 1
        return true
    }

    private mutating func emitQuad(_ s: Segment) {
        if side == .outer { outer.quad(s.control, s.end) } else { inner.quad(s.control, s.end) }
    }

    private mutating func emitLine(_ s: Segment) {
        if side == .outer { outer.line(to: s.end) } else { inner.line(to: s.end) }
    }

    /// 曲线上一点沿法线推出去半个线宽，附带长度归一到半径的切线。
    private func offsetPoint(_ p: Point, _ tangent: Point) -> (Point, Point) {
        let d = PathStroker.withLength(tangent, radius) ?? Point(radius, 0)
        return (Point(p.x + side.rawValue * d.y, p.y - side.rawValue * d.x), d)
    }

    /// 两端切线的交点就是平行线的控制点；切线（近乎）平行时退化成直线，交点落在外面时要再分。
    private func intersectTangents(_ s: inout Segment, placeControl: Bool) -> Fit {
        let a = s.startTangent, b = s.endTangent
        let denominator = PathStroker.cross(a, b)
        if denominator == 0 || !denominator.isFinite {
            s.tangentsOppose = simd_dot(a, b) < 0
            return .line
        }
        s.tangentsOppose = false
        let delta = s.start - s.end
        var numeratorA = PathStroker.cross(b, delta)
        let numeratorB = PathStroker.cross(a, delta)
        if (numeratorA >= 0) == (numeratorB >= 0) {
            let d1 = PathStroker.squaredDistance(s.start, toRayFrom: s.end, along: b)
            let d2 = PathStroker.squaredDistance(s.end, toRayFrom: s.start, along: a)
            return max(d1, d2) <= PathStroker.tolerance * PathStroker.tolerance ? .line : .split
        }
        numeratorA /= denominator
        if numeratorA > numeratorA - 1 {
            if placeControl { s.control = s.start + a * numeratorA }
            return .quad
        }
        s.tangentsOppose = simd_dot(a, b) < 0
        return .line
    }

    /// 逼近的二次曲线离真正的平行线够不够近。`target` 是曲线中点推出去的位置，`origin` 是曲线中点本身。
    private func closeness(_ s: Segment, target: Point, origin: Point) -> Fit {
        let fitted = Quad(s.start, s.control, s.end)
        if PathStroker.isWithin(target, fitted.point(0.5), PathStroker.tolerance) {
            return PathStroker.isSharp(fitted) ? .split : .quad
        }
        let slack = PathStroker.tolerance
        let lo = simd_min(simd_min(s.start, s.control), s.end), hi = simd_max(simd_max(s.start, s.control), s.end)
        if target.x + slack < lo.x || target.x - slack > hi.x || target.y + slack < lo.y || target.y - slack > hi.y { return .split }
        let ray = origin - target
        let r0 = PathStroker.cross(ray, s.start - target)
        let r1 = PathStroker.cross(ray, s.control - target)
        let r2 = PathStroker.cross(ray, s.end - target)
        let roots = CurveMath.unitRoots(r2 + (r0 - 2 * r1), 2 * (r1 - r0), r0)
        guard roots.count == 1 else { return .split }
        let allowed = slack * (1 - abs(roots[0] - 0.5) * 2)
        if PathStroker.isWithin(target, fitted.point(roots[0]), allowed) { return PathStroker.isSharp(fitted) ? .split : .quad }
        return .split
    }

    // MARK: 接头

    private mutating func join(_ kind: Join, to unit: Point, currentIsLine: Bool) {
        let dot = previousUnitNormal.x * unit.x + previousUnitNormal.y * unit.y
        if dot >= 0 && abs(1 - dot) <= PathStroker.nearlyZero { return }
        var before = previousUnitNormal, after = unit
        let clockwise = before.x * after.y > before.y * after.x
        // 外侧接头画在转角张开的那一边
        let swapped = !clockwise
        switch kind {
        case .round:
            if swapped { before = -before; after = -after }
            addArc(from: before, to: after, clockwise: clockwise, onOuter: !swapped)
            joinInside(after * radius, onOuter: swapped)
        case .miter:
            let turnsBack = dot < 0 && abs(1 + dot) <= PathStroker.nearlyZero
            if turnsBack {
                // Skia 在这里不交换内外侧，照搬
                appendLine(previousPoint + after * radius, onOuter: true)
                return joinInside(after * radius, onOuter: false)
            }
            if swapped { before = -before; after = -after }
            var joinsLine = currentIsLine
            if let tip = miterTip(before, after, dot: dot, counterClockwise: swapped) {
                if previousIsLine {
                    if swapped { inner.setLastPoint(previousPoint + tip) } else { outer.setLastPoint(previousPoint + tip) }
                } else {
                    appendLine(previousPoint + tip, onOuter: !swapped)
                }
            } else {
                joinsLine = false
            }
            if !joinsLine { appendLine(previousPoint + after * radius, onOuter: !swapped) }
            joinInside(after * radius, onOuter: swapped)
        }
    }

    private func miterTip(_ before: Point, _ after: Point, dot: Float, counterClockwise: Bool) -> Point? {
        if dot == 0 { return (before + after) * radius }
        let sinHalfAngle = ((1 + dot) / 2).squareRoot()
        if sinHalfAngle < PathStroker.inverseMiterLimit { return nil }
        var middle: Point
        if dot < 0 {
            middle = Point(after.y - before.y, before.x - after.x)
            if counterClockwise { middle = -middle }
        } else {
            middle = before + after
        }
        return PathStroker.withLength(middle, radius / sinHalfAngle) ?? .zero
    }

    private mutating func appendLine(_ p: Point, onOuter: Bool) {
        if onOuter { outer.line(to: p) } else { inner.line(to: p) }
    }

    /// 内侧经过转角本身再出去，免得半径比线段长时露出斜边。
    private mutating func joinInside(_ after: Point, onOuter: Bool) {
        appendLine(previousPoint, onOuter: onOuter)
        appendLine(previousPoint - after, onOuter: onOuter)
    }

    /// 折返处的圆头。四分之一圆用一条二次曲线代替：Skia 在这个半径下转换圆锥曲线得到的也是同一条。
    private mutating func addArc(from start: Point, to stop: Point, clockwise: Bool, onOuter: Bool) {
        let direction: Float = clockwise ? 1 : -1
        let total = atan2(PathStroker.cross(start, stop) * direction, simd_dot(start, stop))
        var remaining = total <= 0 ? total + 2 * .pi : total
        var angle = atan2(start.y, start.x)
        while remaining > PathStroker.nearlyZero {
            let step = min(remaining, .pi / 2)
            let mid = angle + direction * step / 2
            let end = angle + direction * step
            let control = previousPoint + Point(cos(mid), sin(mid)) * (radius / cos(step / 2))
            let p = previousPoint + Point(cos(end), sin(end)) * radius
            if onOuter { outer.quad(control, p) } else { inner.quad(control, p) }
            angle = end
            remaining -= step
        }
    }

    /// 三次曲线的尖点处平行线会断开，补一个圆。
    private mutating func addCircle(at c: Point) {
        let r = radius
        cusps.move(to: Point(c.x + r, c.y))
        cusps.quad(Point(c.x + r, c.y + r), Point(c.x, c.y + r))
        cusps.quad(Point(c.x - r, c.y + r), Point(c.x - r, c.y))
        cusps.quad(Point(c.x - r, c.y - r), Point(c.x, c.y - r))
        cusps.quad(Point(c.x + r, c.y - r), Point(c.x + r, c.y))
        cusps.close()
    }

    // MARK: 向量

    fileprivate static func cross(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { a.x * b.y - a.y * b.x }

    fileprivate static func isDegenerate(_ v: SIMD2<Float>) -> Bool { !(v.x.isFinite && v.y.isFinite) || (v.x == 0 && v.y == 0) }

    private static func withLength(_ v: SIMD2<Float>, _ length: Float) -> SIMD2<Float>? {
        let x = Double(v.x), y = Double(v.y)
        let scale = Double(length) / (x * x + y * y).squareRoot()
        let result = SIMD2(Float(x * scale), Float(y * scale))
        return isDegenerate(result) ? nil : result
    }

    private static func unitNormal(_ v: SIMD2<Float>) -> SIMD2<Float>? {
        withLength(v, 1).map { SIMD2($0.y, -$0.x) }
    }

    private static func isWithin(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ limit: Float) -> Bool {
        simd_length_squared(a - b) <= limit * limit
    }

    fileprivate static func squaredDistance(_ p: SIMD2<Float>, toLineFrom a: SIMD2<Float>, to b: SIMD2<Float>) -> Float {
        let d = b - a
        let t = simd_dot(d, p - a) / simd_dot(d, d)
        return t >= 0 && t <= 1 ? simd_length_squared(a * (1 - t) + b * t - p) : simd_length_squared(p - a)
    }

    private static func squaredDistance(_ p: SIMD2<Float>, toRayFrom a: SIMD2<Float>, along d: SIMD2<Float>) -> Float {
        let t = simd_dot(d, p - a) / simd_dot(d, d)
        return t >= 0 && t <= 1 ? simd_length_squared(a + d * t - p) : simd_length_squared(p - a)
    }

    /// 控制点处的夹角是锐角：这种二次曲线拐得太急，逼近不可信。
    private static func isSharp(_ q: Quad) -> Bool {
        var smaller = q.p1 - q.p0, larger = q.p1 - q.p2
        var largerLength = simd_length_squared(larger)
        if simd_length_squared(smaller) > largerLength {
            largerLength = simd_length_squared(smaller)
            swap(&smaller, &larger)
        }
        guard let scaled = withLength(smaller, largerLength) else { return false }
        return simd_dot(scaled, larger) > 0
    }
}

extension PathStroker {
    fileprivate struct Quad {
        var p0, p1, p2: SIMD2<Float>

        init(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>, _ p2: SIMD2<Float>) { (self.p0, self.p1, self.p2) = (p0, p1, p2) }

        func point(_ t: Float) -> SIMD2<Float> {
            let b = 2 * (p1 - p0)
            let a = p2 - 2 * p1 + p0
            return (a * t + b) * t + p0
        }

        func tangent(_ t: Float) -> SIMD2<Float> {
            var d: SIMD2<Float>
            if (t == 0 && p0 == p1) || (t == 1 && p1 == p2) {
                d = p2 - p0
            } else {
                let b = p1 - p0
                let a = p2 - p1 - b
                d = 2 * (a * t + b)
            }
            return d == .zero ? p2 - p0 : d
        }

        var shape: Shape {
            let ab = isDegenerate(p1 - p0), bc = isDegenerate(p2 - p1)
            if ab && bc { return .point }
            if ab || bc { return .line }
            guard isStraight else { return .curve }
            // 三点共线但控制点跑到了两端之外：曲线走出去又折回来
            let a = p1 - p0, b = p0 - p1 - p1 + p2
            let numerator = -(a.x * b.x + a.y * b.y), denominator = b.x * b.x + b.y * b.y
            guard numerator > 0, numerator < denominator else { return .line }
            return .foldedLine([point(numerator / denominator)])
        }

        private var isStraight: Bool {
            let pts = [p0, p1, p2]
            var best: Float = -1
            var ends = (0, 1)
            for i in 0..<2 {
                for j in (i + 1)..<3 {
                    let extent = simd_reduce_max(simd_abs(pts[j] - pts[i]))
                    if best < extent { best = extent; ends = (i, j) }
                }
            }
            let middle = ends.0 ^ ends.1 ^ 3
            return squaredDistance(pts[middle], toLineFrom: pts[ends.0], to: pts[ends.1]) <= best * best * 0.000005
        }
    }

    fileprivate struct Cubic {
        var p0, p1, p2, p3: SIMD2<Float>

        init(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>, _ p2: SIMD2<Float>, _ p3: SIMD2<Float>) {
            (self.p0, self.p1, self.p2, self.p3) = (p0, p1, p2, p3)
        }

        func point(_ t: Float) -> SIMD2<Float> {
            let a = p3 + 3 * (p1 - p2) - p0
            let b = 3 * (p2 - 2 * p1 + p0)
            let c = 3 * (p1 - p0)
            return ((a * t + b) * t + c) * t + p0
        }

        func derivative(_ t: Float) -> SIMD2<Float> {
            let a = p3 + 3 * (p1 - p2) - p0
            let b = 2 * (p2 - 2 * p1 + p0)
            return (a * t + b) * t + (p1 - p0)
        }

        func tangent(_ t: Float) -> SIMD2<Float> {
            var d: SIMD2<Float>
            if t == 0 && p0 == p1 {
                d = p2 - p0
            } else if t == 1 && p2 == p3 {
                d = p3 - p1
            } else {
                d = derivative(t)
            }
            if d == .zero {
                if abs(t) <= nearlyZero {
                    d = p2 - p0
                } else if abs(1 - t) <= nearlyZero {
                    d = p3 - p1
                } else {
                    let ab = p0 + (p1 - p0) * t, bc = p1 + (p2 - p1) * t, cd = p2 + (p3 - p2) * t
                    let abc = ab + (bc - ab) * t, bcd = bc + (cd - bc) * t
                    let middle = abc + (bcd - abc) * t
                    d = middle - abc
                    if d == .zero { d = middle - ab }
                }
            }
            return d == .zero ? p3 - p0 : d
        }

        /// 终点处的切线；两头的控制点都塌在端点上时没有意义。
        var endTangent: SIMD2<Float>? {
            var ab = p1 - p0, cd = p3 - p2
            if isDegenerate(ab) && isDegenerate(cd) { return nil }
            if isDegenerate(ab) { ab = p2 - p0 }
            if isDegenerate(cd) { cd = p3 - p1 }
            return isDegenerate(ab) || isDegenerate(cd) ? nil : cd
        }

        var shape: Shape {
            let degenerate = [p1 - p0, p2 - p1, p3 - p2].filter(isDegenerate).count
            if degenerate == 3 { return .point }
            if degenerate == 2 { return .line }
            guard isStraight else { return .curve }
            let folds = maxCurvature.filter { $0 > 0 && $0 < 1 }.map(point).filter { $0 != p0 && $0 != p3 }
            return folds.isEmpty ? .line : .foldedLine(folds)
        }

        private var isStraight: Bool {
            let pts = [p0, p1, p2, p3]
            var best: Float = -1
            var ends = (0, 1)
            for i in 0..<3 {
                for j in (i + 1)..<4 {
                    let extent = simd_reduce_max(simd_abs(pts[j] - pts[i]))
                    if best < extent { best = extent; ends = (i, j) }
                }
            }
            let slop = best * best * 0.00001
            return (0..<4).allSatisfy {
                $0 == ends.0 || $0 == ends.1 || squaredDistance(pts[$0], toLineFrom: pts[ends.0], to: pts[ends.1]) <= slop
            }
        }

        var inflections: [Float] {
            let a = p1 - p0
            let b = p2 - 2 * p1 + p0
            let c = p3 + 3 * (p1 - p2) - p0
            return CurveMath.unitRoots(b.x * c.y - b.y * c.x, a.x * c.y - a.y * c.x, a.x * b.y - a.y * b.x)
        }

        /// 曲率极值处的参数：解 F'·F'' = 0。
        private var maxCurvature: [Float] {
            func terms(_ s0: Float, _ s1: Float, _ s2: Float, _ s3: Float) -> SIMD4<Float> {
                let a = s1 - s0, b = s2 - 2 * s1 + s0, c = s3 + 3 * (s1 - s2) - s0
                return SIMD4(c * c, 3 * b * c, 2 * b * b + c * a, a * b)
            }
            let k = terms(p0.x, p1.x, p2.x, p3.x) + terms(p0.y, p1.y, p2.y, p3.y)
            if abs(k[0]) <= nearlyZero { return CurveMath.unitRoots(k[1], k[2], k[3]) }
            let a = k[1] / k[0], b = k[2] / k[0], c = k[3] / k[0]
            let q = (a * a - b * 3) / 9
            let r = (2 * a * a * a - 9 * a * b + 27 * c) / 54
            func pin(_ v: Float) -> Float { max(0, min(1, v)) }
            if r * r - q * q * q < 0 {
                let theta = acos(max(-1, min(1, r / (q * q * q).squareRoot())))
                let scale = -2 * q.squareRoot()
                let roots = [theta, theta + 2 * .pi, theta - 2 * .pi].map { pin(scale * cos($0 / 3) - a / 3) }.sorted()
                return roots.enumerated().filter { $0.offset == 0 || roots[$0.offset - 1] != $0.element }.map(\.element)
            }
            var s = pow(abs(r) + (r * r - q * q * q).squareRoot(), Float(0.3333333))
            if r > 0 { s = -s }
            if s != 0 { s += q / s }
            return [pin(s - a / 3)]
        }

        var cusp: Float? {
            if p0 == p1 || p2 == p3 { return nil }
            func sameSide(_ a: SIMD2<Float>, _ b: SIMD2<Float>, line from: SIMD2<Float>, _ to: SIMD2<Float>) -> Bool {
                cross(to - from, a - from) * cross(to - from, b - from) >= 0
            }
            if sameSide(p0, p1, line: p2, p3) || sameSide(p2, p3, line: p0, p1) { return nil }
            let precision = (simd_length_squared(p1 - p0) + simd_length_squared(p2 - p1) + simd_length_squared(p3 - p2)) * 1e-8
            return maxCurvature.first { $0 > 0 && $0 < 1 && simd_length_squared(derivative($0)) < precision }
        }
    }
}
