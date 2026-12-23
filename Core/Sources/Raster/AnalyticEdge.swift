import simd

/// 16.16 定点数。解析式抗锯齿的精度全由它决定，和 Skia 一样用 32 位。
typealias Fixed = Int32

extension Fixed {
    static let one: Fixed = 1 << 16
    /// 竖直边没有 1/dx，用最大值顶替
    static let vertical = Fixed.max

    @inline(__always) var ceiling: Fixed { (self &+ 0xFFFF) & ~0xFFFF }
    @inline(__always) var ceilingInt: Int { Int((self &+ 0xFFFF) >> 16) }
    @inline(__always) var floorInt: Int { Int(self >> 16) }

    @inline(__always) static func product(_ a: Fixed, _ b: Fixed) -> Fixed { Fixed(truncatingIfNeeded: (Int64(a) * Int64(b)) >> 16) }

    @inline(__always) static func saturatingSum(_ a: Fixed, _ b: Fixed) -> Fixed {
        let (sum, overflow) = a.addingReportingOverflow(b)
        return overflow ? (a < 0 ? .min : .max) : sum
    }

    /// y 只取 1/4 像素的整数倍，扫描带的高度才只有 1、1/2、1/4 三种。
    @inline(__always) var snappedToQuarter: Fixed { ((self &+ (Fixed.one >> 3)) >> 14) << 14 }
}

/// 26.6 定点数相除，结果 16.16。小分母走倒数表的精度（截断的 2²²/x），和真除法差的那一点会影响到最终像素。
private func slope(_ dx: Int32, _ dy: Int32) -> Fixed {
    if abs(dy) >= 8 && abs(dy) < 1024 && abs(dx) < 4096 { return (dx &* reciprocal(dy)) >> 6 }
    return exactSlope(dx, dy)
}

private func exactSlope(_ dx: Int32, _ dy: Int32) -> Fixed {
    if Int16(exactly: dx) != nil { return (dx << 16) / dy }
    return Fixed(clamping: (Int64(dx) << 16) / Int64(dy))
}

private func reciprocal(_ x: Int32) -> Fixed { x == 0 ? 0 : (1 << 22) / x }

/// 一条 y 单调的边；曲线边内部用前向差分一段段变成直线。
struct AnalyticEdge {
    enum Kind { case line, quad, cubic }

    var next: UnsafeMutablePointer<AnalyticEdge>?
    var previous: UnsafeMutablePointer<AnalyticEdge>?
    var x: Fixed = 0, dx: Fixed = 0, upperX: Fixed = 0
    var y: Fixed = 0, upperY: Fixed = 0, lowerY: Fixed = 0
    /// |1/dx|，只用来算梯形两端的小三角形
    var dy: Fixed = 0
    var kind = Kind.line
    var winding: Int32 = 1
    /// 曲线还剩几段：二次为正，三次为负
    var remaining: Int32 = 0
    var shift: Int32 = 0
    var downShift: Int32 = 0

    // 曲线的前向差分
    var cx: Fixed = 0, cy: Fixed = 0
    var d1x: Fixed = 0, d1y: Fixed = 0
    var d2x: Fixed = 0, d2y: Fixed = 0
    var d3x: Fixed = 0, d3y: Fixed = 0
    var lastX: Fixed = 0, lastY: Fixed = 0
    var snappedX: Fixed = 0, snappedY: Fixed = 0

    @inline(__always) mutating func go(to newY: Fixed) {
        if newY == y &+ Fixed.one {
            x = x &+ dx
        } else if newY != y {
            x = upperX &+ Fixed.product(dx, newY &- upperY)
        }
        y = newY
    }

    @inline(__always) mutating func go(to newY: Fixed, shift: Int32) {
        y = newY
        x = x &+ (dx >> shift)
    }

    // MARK: 直线

    mutating func setLine(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>) -> Bool {
        var x0 = Fixed(p0.x * 256) << 8, y0 = (Fixed(p0.y * 256) << 8).snappedToQuarter
        var x1 = Fixed(p1.x * 256) << 8, y1 = (Fixed(p1.y * 256) << 8).snappedToQuarter
        if y0 > y1 {
            swap(&x0, &x1)
            swap(&y0, &y1)
            winding = -1
        }
        let height = (y1 &- y0) >> 10
        guard height != 0 else { return false }
        let run = (x1 &- x0) >> 10
        let m = slope(run, height)
        (x, dx, upperX, y, upperY, lowerY) = (x0, m, x0, y0, y0, y1)
        dy = run == 0 || m == 0 ? Fixed.vertical : abs(m) < 1024 ? reciprocal(abs(m)) : abs(slope(height, run))
        return true
    }

    private mutating func setPiece(_ x0: Fixed, _ y0: Fixed, _ x1: Fixed, _ y1: Fixed, slope m: Fixed) -> Bool {
        var (x0, y0, x1, y1) = (x0, y0, x1, y1)
        // 三次曲线只在 y 极值处切开，定点误差下仍可能倒退
        if y0 > y1 {
            swap(&x0, &x1)
            swap(&y0, &y1)
            winding = -winding
        }
        let run = (x1 &- x0) >> 10, height = (y1 &- y0) >> 10
        guard height != 0 else { return false }
        let steepness = abs(m >> 10)
        (x, dx, upperX, y, upperY, lowerY) = (x0, m, x0, y0, y0, y1)
        dy = run == 0 || m == 0 ? Fixed.vertical : steepness < 1024 ? reciprocal(steepness) : abs(slope(height, run))
        return true
    }

    // MARK: 二次曲线

    mutating func setQuad(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>, _ p2: SIMD2<Float>) -> Bool {
        kind = .quad
        var (x0, y0) = AnalyticEdge.subpixels(p0)
        let (x1, y1) = AnalyticEdge.subpixels(p1)
        var (x2, y2) = AnalyticEdge.subpixels(p2)
        if y0 > y2 {
            swap(&x0, &x2)
            swap(&y0, &y2)
            winding = -1
        }
        if (y0 &+ 32) >> 6 == (y2 &+ 32) >> 6 { return false }
        let steps = max(1, min(6, AnalyticEdge.subdivisions((x1 &* 2 &- x0 &- x2) >> 2, (y1 &* 2 &- y0 &- y2) >> 2)))
        remaining = 1 << steps
        shift = steps - 1

        func differences(_ v0: Int32, _ v1: Int32, _ v2: Int32) -> (first: Fixed, second: Fixed) {
            let a = (v0 &- v1 &- v1 &+ v2) << 9, b = (v1 &- v0) << 10
            return ((b &+ (a >> steps)) >> 2, (a >> (steps - 1)) >> 2)
        }
        (d1x, d2x) = differences(x0, x1, x2)
        (d1y, d2y) = differences(y0, y1, y2)
        (cx, cy) = ((x0 << 10) >> 2, ((y0 << 10) >> 2).snappedToQuarter)
        (lastX, lastY) = ((x2 << 10) >> 2, ((y2 << 10) >> 2).snappedToQuarter)
        (snappedX, snappedY) = (cx, cy)
        return advanceQuad()
    }

    mutating func advanceQuad() -> Bool {
        var done = false
        var (newX, newY) = (cx, cy)
        var (newSnappedX, newSnappedY) = (snappedX, snappedY)
        repeat {
            let (oldX, oldY) = (newX, newY)
            (newX, newY, newSnappedX, newSnappedY) = (lastX, lastY, lastX, lastY)
            var m = Fixed.vertical
            remaining -= 1
            if remaining > 0 {
                newX = oldX &+ (d1x >> shift)
                newY = oldY &+ (d1y >> shift)
                if abs(d1y >> shift) >= Fixed.one * 2 && Int64(abs(d1y)) << 6 > Int64(abs(d1x)) {
                    // 够陡时直接跳到整数行，省得在行中间多切一刀
                    let rise = (newY &- snappedY) >> 10
                    if rise != 0 { m = slope((newX &- snappedX) >> 10, rise) }
                    newSnappedY = min(lastY, (newY &+ 0x8000) & ~0xFFFF)
                    newSnappedX = newX &- Fixed.product(m, newY &- newSnappedY)
                } else {
                    newSnappedY = min(lastY, newY.snappedToQuarter)
                    newSnappedX = newX
                    let rise = (newSnappedY &- snappedY) >> 10
                    if rise != 0 { m = slope((newX &- snappedX) >> 10, rise) }
                }
                d1x = d1x &+ d2x
                d1y = d1y &+ d2y
            } else {
                let rise = (newY &- snappedY) >> 10
                if rise != 0 { m = slope((newX &- snappedX) >> 10, rise) }
            }
            // 平得没有高度的小段先攒着，起点不动，和后面的合成一条线
            if m < Fixed.vertical { done = setPiece(snappedX, snappedY, newSnappedX, newSnappedY, slope: m) }
        } while remaining > 0 && !done
        (cx, cy) = (newX, newY)
        (snappedX, snappedY) = (newSnappedX, newSnappedY)
        return done
    }

    // MARK: 三次曲线

    mutating func setCubic(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>, _ p2: SIMD2<Float>, _ p3: SIMD2<Float>) -> Bool {
        kind = .cubic
        var (x0, y0) = AnalyticEdge.subpixels(p0), (x1, y1) = AnalyticEdge.subpixels(p1)
        var (x2, y2) = AnalyticEdge.subpixels(p2), (x3, y3) = AnalyticEdge.subpixels(p3)
        if y0 > y3 {
            swap(&x0, &x3)
            swap(&x1, &x2)
            swap(&y0, &y3)
            swap(&y1, &y2)
            winding = -1
        }
        if (y0 &+ 32) >> 6 == (y3 &+ 32) >> 6 { return false }

        func bulge(_ a: Int32, _ b: Int32, _ c: Int32, _ d: Int32) -> Int32 {
            let third = ((a &* 8 &- b &* 15 &+ c &* 6 &+ d) &* 19) >> 9
            let twoThirds = ((a &+ b &* 6 &- c &* 15 &+ d &* 8) &* 19) >> 9
            return max(abs(third), abs(twoThirds))
        }
        let steps = min(6, AnalyticEdge.subdivisions(bulge(x0, x1, x2, x3), bulge(y0, y1, y2, y3)) + 1)
        var up: Int32 = 6
        var down = steps + up - 10
        if down < 0 {
            down = 0
            up = 10 - steps
        }
        remaining = -(1 << steps)
        shift = steps
        downShift = down

        func differences(_ a: Int32, _ b: Int32, _ c: Int32, _ d: Int32) -> (Fixed, Fixed, Fixed) {
            let k1 = (3 &* (b &- a)) << up
            let k2 = (3 &* (a &- b &- b &+ c)) << up
            let k3 = (d &+ 3 &* (b &- c) &- a) << up
            let third = (3 * Int64(k3)) >> (steps - 1)
            return ((k1 &+ (k2 >> steps) &+ (k3 >> (2 * steps))) >> 2,
                    Fixed(truncatingIfNeeded: 2 * Int64(k2) + third) >> 2,
                    Fixed(truncatingIfNeeded: third) >> 2)
        }
        (d1x, d2x, d3x) = differences(x0, x1, x2, x3)
        (d1y, d2y, d3y) = differences(y0, y1, y2, y3)
        (cx, cy) = ((x0 << 10) >> 2, ((y0 << 10) >> 2).snappedToQuarter)
        snappedY = cy
        (lastX, lastY) = ((x3 << 10) >> 2, ((y3 << 10) >> 2).snappedToQuarter)
        return advanceCubic()
    }

    mutating func advanceCubic() -> Bool {
        var done = false
        var (oldX, oldY) = (cx, cy)
        repeat {
            var newX = lastX, newY = lastY
            remaining += 1
            if remaining < 0 {
                newX = oldX &+ (d1x >> downShift)
                d1x = d1x &+ (d2x >> shift)
                d2x = d2x &+ d3x
                newY = oldY &+ (d1y >> downShift)
                d1y = d1y &+ (d2y >> shift)
                d2y = d2y &+ d3y
            }
            newY = max(newY, oldY)
            var newSnappedY = newY.snappedToQuarter
            if lastY < newSnappedY {
                newSnappedY = lastY
                remaining = 0
            }
            let rise = (newSnappedY &- snappedY) >> 10
            let m = rise == 0 ? Fixed.vertical : exactSlope((newX &- oldX) >> 10, rise)
            done = setPiece(oldX, snappedY, newX, newSnappedY, slope: m)
            (oldX, oldY) = (newX, newY)
            snappedY = newSnappedY
        } while remaining < 0 && !done
        (cx, cy) = (oldX, oldY)
        return done
    }

    /// 走完一段后接下一段；没有下一段返回 false。接缝处沿用当前的 x，不让边的左右次序乱掉。
    mutating func advance() -> Bool {
        switch kind {
        case .quad where remaining > 0:
            (snappedX, snappedY) = (x, y)
            return advanceQuad()
        case .cubic where remaining < 0:
            (cx, snappedY) = (x, y)
            return advanceCubic()
        default:
            return false
        }
    }

    /// 1/256 像素，向零截断
    private static func subpixels(_ p: SIMD2<Float>) -> (Int32, Int32) { (Int32(p.x * 256), Int32(p.y * 256)) }

    /// 曲线要对半切几次才看不出是折线
    private static func subdivisions(_ dx: Int32, _ dy: Int32) -> Int32 {
        let (a, b) = (abs(dx), abs(dy))
        let distance = (max(a, b) + min(a, b) / 2 + 16) >> 5
        return Int32(32 - distance.leadingZeroBitCount) >> 1
    }
}
