import simd

/// 把填充轮廓变成 8 位覆盖率（非零环绕），照 Skia 的解析式抗锯齿：
/// 按扫描带算梯形面积，连定点精度、近似公式和 0 / 255 附近的取整都一样。
enum CoverageScanner {
    /// 返回 `width * height` 字节。路径坐标就是掩膜坐标，整条路径必须落在掩膜里。
    static func coverage(of path: OutlinePath, width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height)
        guard let bounds = path.controlBounds else { return pixels }
        let left = Int(bounds.min.x.rounded(.down)), right = Int(bounds.max.x.rounded(.up))
        let top = Int(bounds.min.y.rounded(.down)), bottom = Int(bounds.max.y.rounded(.up))
        guard left >= 0, top >= 0, right <= width, bottom <= height, left < right, top < bottom else { return pixels }

        // 小图先记在一整块里，大图逐行累加再写出：Skia 的两条路对接近 0 / 255 的值处理不同
        let isSmall = right - left <= 32 && ((right - left + 3) & ~3) * (bottom - top) <= 1024
        if let rect = path.axisAlignedRect, let coverage = RectCoverage(rect, isSmall: isSmall) {
            for y in top..<bottom {
                for x in left..<right { pixels[y * width + x] = coverage.alpha(x, y) }
            }
            return pixels
        }

        let edges = EdgeList(path)
        defer { edges.deallocate() }
        guard edges.count > 0 else { return pixels }
        var rows = RowAccumulator(left: left, right: right, top: top, bottom: bottom, isSmall: isSmall)
        var walker = EdgeWalker(edges, left: Fixed(left) << 16, right: Fixed(right) << 16)
        // 点够多时本来就有足够的分数扫描线，交点不用另外找
        walker.skipsIntersections = path.points.count > (bottom - top) * 2
        walker.run(top: Fixed(top) << 16, bottom: Fixed(bottom) << 16, into: &rows)
        rows.flush()
        for y in top..<bottom {
            for x in left..<right { pixels[y * width + x] = rows.alpha(x, y) }
        }
        return pixels
    }
}

/// 轴对齐矩形的覆盖率：横竖两个方向各算各的，相乘。
private struct RectCoverage {
    private let min, max: SIMD2<Float>
    private let rounds: Bool

    init?(_ rect: (min: SIMD2<Float>, max: SIMD2<Float>), isSmall: Bool) {
        if isSmall {
            // 太窄的矩形 Skia 仍按普通轮廓走
            guard rect.max.x.rounded(.up) - rect.min.x.rounded(.down) >= 3 else { return nil }
            (min, max) = (rect.min, rect.max)
            rounds = false
        } else {
            func onGrid(_ p: SIMD2<Float>) -> SIMD2<Float> {
                SIMD2(Float(Fixed(p.x * 256)) / 256, Float((Fixed(p.y * 256) << 8).snappedToQuarter) / 65536)
            }
            (min, max) = (onGrid(rect.min), onGrid(rect.max))
            rounds = true
        }
    }

    func alpha(_ x: Int, _ y: Int) -> UInt8 {
        let cell = SIMD2(Float(x), Float(y))
        let size = simd_max(simd_min(cell + 1, max) - simd_max(cell, min), .zero)
        let value = size.x * size.y * 255
        return RowAccumulator.snapped(UInt8(rounds ? value.rounded() : value))
    }
}

// MARK: - 逐行累加

/// 收集一行行梯形的覆盖率。
private struct RowAccumulator {
    let left: Int, top: Int, width: Int, height: Int
    private let isSmall: Bool
    /// 前后各多一个字节：定点误差可能写到行外一格
    private var output: [UInt8]
    private var pending: [UInt8]
    private var pendingRow: Int?

    init(left: Int, right: Int, top: Int, bottom: Int, isSmall: Bool) {
        (self.left, self.top, width, height) = (left, top, right - left, bottom - top)
        self.isSmall = isSmall
        output = [UInt8](repeating: 0, count: width * height + 2)
        pending = [UInt8](repeating: 0, count: isSmall ? 0 : width)
    }

    func alpha(_ x: Int, _ y: Int) -> UInt8 { output[(y - top) * width + x - left + 1] }

    static func snapped(_ a: UInt8) -> UInt8 { a > 247 ? 255 : a < 8 ? 0 : a }

    private static func partial(_ alpha: UInt8, of full: UInt8) -> UInt8 { UInt8((Int(alpha) * Int(full)) >> 8) }

    private static func saturatingSum(_ a: UInt8, _ b: UInt8) -> UInt8 {
        let (sum, overflow) = a.addingReportingOverflow(b)
        return overflow ? 255 : sum
    }

    private mutating func addToSmall(_ x: Int, _ y: Int, _ alpha: UInt8) {
        let i = (y - top) * width + x - left + 1
        guard output.indices.contains(i) else { return }
        output[i] = RowAccumulator.saturatingSum(output[i], alpha)
    }

    /// 整行高、互不挨着的段直接写进结果。
    private mutating func write(_ x: Int, _ y: Int, _ alpha: UInt8) {
        guard alpha != 0, x >= left, x < left + width else { return }
        let i = (y - top) * width + x - left + 1
        let below = Int(output[i])
        output[i] = UInt8(Int(alpha) + ((255 - Int(alpha)) * below + 127) / 255)
    }

    private mutating func accumulate(_ x: Int, _ y: Int, _ alpha: UInt8) {
        if pendingRow != y {
            flush()
            pendingRow = y
        }
        guard x >= left, x < left + width else { return }
        pending[x - left] = RowAccumulator.saturatingSum(pending[x - left], alpha)
    }

    mutating func flush() {
        guard let y = pendingRow else { return }
        for x in 0..<width where pending[x] != 0 {
            write(left + x, y, RowAccumulator.snapped(pending[x]))
            pending[x] = 0
        }
        pendingRow = nil
    }

    mutating func addSingle(_ x: Int, _ y: Int, _ alpha: UInt8, full: UInt8, isolated: Bool) {
        let direct = full == 255 && isolated
        if isSmall {
            let i = (y - top) * width + x - left + 1
            if direct { if output.indices.contains(i) { output[i] = alpha } } else { addToSmall(x, y, RowAccumulator.partial(alpha, of: full)) }
        } else if direct {
            write(x, y, alpha)
        } else {
            accumulate(x, y, RowAccumulator.partial(alpha, of: full))
        }
    }

    mutating func add(_ x: Int, _ y: Int, _ alpha: UInt8, full: UInt8, isolated: Bool) {
        if isSmall { addToSmall(x, y, alpha) } else if full == 255 && isolated { write(x, y, alpha) } else { accumulate(x, y, alpha) }
    }

    mutating func addSpan(_ x: Int, _ y: Int, count: Int, full: UInt8, isolated: Bool) {
        // 越界的整段 Skia 是直接丢掉的，不是裁短
        if !isSmall && !(full == 255 && isolated) && (x < left || x + count > left + width) { return }
        for i in 0..<count { add(x + i, y, full, full: full, isolated: isolated) }
    }
}

// MARK: - 梯形

/// 一条扫描带里左右两条边夹出的梯形：上边 ul...ur，下边 ll...lr。
private struct Trapezoid {
    var ul, ur, ll, lr: Fixed
    /// 左右两条边的 |dy/dx|
    var leftDY, rightDY: Fixed

    private static func alpha(_ l1: Fixed, _ l2: Fixed) -> UInt8 { UInt8(truncatingIfNeeded: ((l1 &+ l2) / 2) >> 8) }

    /// 直角三角形 (a, a·b) 的面积，近似
    private static func triangle(_ a: Fixed, _ b: Fixed) -> UInt8 {
        UInt8(truncatingIfNeeded: ((a >> 11) &* (a >> 11) &* (b >> 11)) >> 8)
    }

    mutating func add(to rows: inout RowAccumulator, y: Int, full: UInt8, isolated: Bool) {
        guard ul <= ur else { return }
        if ll > lr {
            // 精度不够造成的交叉，取个大概的交点
            ll = (max(min(ul, ll), min(ur, lr)) &+ min(max(ul, ll), max(ur, lr))) / 2
            lr = ll
        }
        if ul == ur && ll == lr { return }
        if ul > ll { swap(&ul, &ll) }
        if ur > lr { swap(&ur, &lr) }

        let solidLeft = ll.ceiling, solidRight = ur & ~0xFFFF
        guard solidLeft <= solidRight else {
            return addSlanted(to: &rows, y: y, full: full, isolated: isolated)
        }
        if ul < solidLeft {
            let columns = (solidLeft &- ul).ceilingInt
            if columns == 1 {
                rows.addSingle(ul.floorInt, y, Trapezoid.alpha(solidLeft &- ul, solidLeft &- ll), full: full, isolated: isolated)
            } else if columns == 2 {
                let first = solidLeft &- .one &- ul, second = ll &- ul &- first
                rows.add(ul.floorInt, y, Trapezoid.triangle(first, leftDY), full: full, isolated: isolated)
                rows.add(ul.floorInt + 1, y, full &- Trapezoid.triangle(second, leftDY), full: full, isolated: isolated)
            } else {
                Trapezoid(ul: ul, ur: solidLeft, ll: ll, lr: solidLeft, leftDY: leftDY, rightDY: .vertical)
                    .addSlanted(to: &rows, y: y, full: full, isolated: isolated)
            }
        }
        if solidLeft < solidRight {
            rows.addSpan(solidLeft.floorInt, y, count: (solidRight &- solidLeft).floorInt, full: full, isolated: isolated)
        }
        if lr > solidRight {
            let columns = (lr &- solidRight).ceilingInt
            if columns == 1 {
                rows.addSingle(solidRight.floorInt, y, Trapezoid.alpha(ur &- solidRight, lr &- solidRight), full: full, isolated: isolated)
            } else if columns == 2 {
                let first = solidRight &+ .one &- ur, second = lr &- ur &- first
                rows.add(solidRight.floorInt, y, full &- Trapezoid.triangle(first, rightDY), full: full, isolated: isolated)
                rows.add(solidRight.floorInt + 1, y, Trapezoid.triangle(second, rightDY), full: full, isolated: isolated)
            } else {
                Trapezoid(ul: solidRight, ur: ur, ll: solidRight, lr: lr, leftDY: .vertical, rightDY: rightDY)
                    .addSlanted(to: &rows, y: y, full: full, isolated: isolated)
            }
        }
    }

    /// 中间没有整列实心的情形：先当全满，再减掉左右两块空的。
    private func addSlanted(to rows: inout RowAccumulator, y: Int, full: UInt8, isolated: Bool) {
        let left = ul.floorInt, count = lr.ceilingInt - left
        if count == 1 {
            return rows.addSingle(left, y, Trapezoid.alpha(ur &- ul, lr &- ll), full: full, isolated: isolated)
        }
        var alphas = [UInt8](repeating: full, count: count)
        func subtract(_ i: Int, _ value: UInt8) { alphas[i] = alphas[i] > value ? alphas[i] - value : 0 }

        let ulInt = ul.floorInt, llInt = ll.ceilingInt
        let ulBase = Fixed(ulInt) << 16
        if ulInt + 2 == llInt {
            let first = ulBase &+ .one &- ul, second = ll &- ul &- first
            subtract(0, full &- Trapezoid.triangle(first, leftDY))
            subtract(1, Trapezoid.triangle(second, leftDY))
        } else {
            for (i, a) in Trapezoid.belowLine(ul &- ulBase, ll &- ulBase, leftDY, full: full).enumerated() { subtract(ulInt - left + i, a) }
        }

        let urInt = ur.floorInt, lrInt = lr.ceilingInt
        let urBase = Fixed(urInt) << 16
        if urInt + 2 == lrInt {
            let first = urBase &+ .one &- ur, second = lr &- ur &- first
            subtract(count - 2, Trapezoid.triangle(first, rightDY))
            subtract(count - 1, full &- Trapezoid.triangle(second, rightDY))
        } else {
            for (i, a) in Trapezoid.aboveLine(ur &- urBase, lr &- urBase, rightDY, full: full).enumerated() { subtract(urInt - left + i, a) }
        }
        for i in 0..<count { rows.add(left + i, y, alphas[i], full: full, isolated: isolated) }
    }

    /// 斜线（上端 l、下端 r）右上方那块在各列里的面积
    private static func aboveLine(_ l: Fixed, _ r: Fixed, _ dy: Fixed, full: UInt8) -> [UInt8] {
        let columns = r.ceilingInt
        if columns == 0 { return [] }
        if columns == 1 {
            let a = UInt8(truncatingIfNeeded: ((1 << 17) &- l &- r) >> 9)
            return [UInt8((Int(a) * Int(full)) >> 8)]
        }
        var alphas = [UInt8](repeating: 0, count: columns)
        let first = Fixed.one &- l, last = r &- Fixed((columns - 1) << 16)
        let firstHeight = Fixed.product(first, dy)
        alphas[0] = UInt8(truncatingIfNeeded: Fixed.product(first, firstHeight) >> 9)
        var area = Fixed.saturatingSum(firstHeight, dy >> 1)
        for i in 1..<max(1, columns - 1) {
            alphas[i] = UInt8(truncatingIfNeeded: area >> 8)
            area = Fixed.saturatingSum(area, dy)
        }
        alphas[columns - 1] = full &- triangle(last, dy)
        return alphas
    }

    /// 斜线左下方那块在各列里的面积
    private static func belowLine(_ l: Fixed, _ r: Fixed, _ dy: Fixed, full: UInt8) -> [UInt8] {
        let columns = r.ceilingInt
        if columns == 0 { return [] }
        if columns == 1 { return [UInt8((Int(alpha(l, r)) * Int(full)) >> 8)] }
        var alphas = [UInt8](repeating: 0, count: columns)
        let first = Fixed.one &- l, last = r &- Fixed((columns - 1) << 16)
        let lastHeight = Fixed.product(last, dy)
        alphas[columns - 1] = UInt8(truncatingIfNeeded: Fixed.product(last, lastHeight) >> 9)
        var area = Fixed.saturatingSum(lastHeight, dy >> 1)
        for i in stride(from: columns - 2, to: 0, by: -1) {
            alphas[i] = UInt8(truncatingIfNeeded: area >> 8)
            area = Fixed.saturatingSum(area, dy)
        }
        alphas[0] = full &- triangle(first, dy)
        return alphas
    }
}

// MARK: - 边表

private struct EdgeList {
    typealias EdgePointer = UnsafeMutablePointer<AnalyticEdge>

    /// [0] 是表头哨兵，[1...count] 是边，再后面是表尾哨兵
    private let storage: EdgePointer
    private(set) var count = 0

    init(_ path: OutlinePath) {
        // 一条三次曲线最多切成三段，每个轮廓收口再补一条直线
        storage = .allocate(capacity: path.verbs.count * 3 + 2)
        storage.initialize(repeating: AnalyticEdge(), count: path.verbs.count * 3 + 2)
        build(path)
    }

    func deallocate() { storage.deallocate() }

    private mutating func build(_ path: OutlinePath) {
        var i = 0
        var start = SIMD2<Float>.zero, current = SIMD2<Float>.zero
        var isOpen = false
        func closeContour(_ list: inout EdgeList) {
            if isOpen { list.addLine(current, start) }
            isOpen = false
            current = start
        }
        for verb in path.verbs {
            switch verb {
            case .move:
                closeContour(&self)
                start = path.points[i]
                current = start
                i += 1
            case .line:
                addLine(current, path.points[i])
                current = path.points[i]
                isOpen = true
                i += 1
            case .quad:
                for p in CurveMath.monotonicQuads([current, path.points[i], path.points[i + 1]]) {
                    append { $0.setQuad(p[0], p[1], p[2]) }
                }
                current = path.points[i + 1]
                isOpen = true
                i += 2
            case .cubic:
                for p in CurveMath.monotonicCubics([current, path.points[i], path.points[i + 1], path.points[i + 2]]) {
                    append { $0.setCubic(p[0], p[1], p[2], p[3]) }
                }
                current = path.points[i + 2]
                isOpen = true
                i += 3
            case .close:
                closeContour(&self)
            }
        }
        closeContour(&self)
    }

    private mutating func append(_ setUp: (inout AnalyticEdge) -> Bool) {
        var edge = AnalyticEdge()
        guard setUp(&edge) else { return }
        count += 1
        storage[count] = edge
    }

    private mutating func addLine(_ a: SIMD2<Float>, _ b: SIMD2<Float>) {
        var edge = AnalyticEdge()
        guard edge.setLine(a, b) else { return }
        if edge.dx == 0, count > 0, storage[count].kind == .line, storage[count].dx == 0, storage[count].x == edge.x {
            switch storage[count].absorb(edge) {
            case .cancelled: count -= 1; return
            case .merged: return
            case .separate: break
            }
        }
        count += 1
        storage[count] = edge
    }

    /// 按起点从上到下、从左到右排好并串成双向链表。
    func link(left: Fixed, right: Fixed) -> EdgePointer {
        let head = storage, tail = storage + count + 1
        var order = (1...count).map { storage + $0 }
        order.sort {
            let (a, b) = ($0.pointee, $1.pointee)
            if a.upperY != b.upperY { return a.upperY < b.upperY }
            return a.x != b.x ? a.x < b.x : a.dx < b.dx
        }
        head.pointee.upperY = .min
        head.pointee.lowerY = .min
        head.pointee.x = left
        tail.pointee.upperY = .max
        tail.pointee.lowerY = .max
        tail.pointee.x = right
        var previous = head
        for edge in order + [tail] {
            previous.pointee.next = edge
            edge.pointee.previous = previous
            previous = edge
        }
        return head
    }
}

extension AnalyticEdge {
    fileprivate enum Merge { case separate, merged, cancelled }

    /// 首尾相接的竖线并成一条，方向相反的抵消掉。
    fileprivate mutating func absorb(_ edge: AnalyticEdge) -> Merge {
        func touches(_ a: Fixed, _ b: Fixed) -> Bool { abs(a &- b) < 0x100 }
        if edge.winding == winding {
            if edge.lowerY == upperY {
                upperY = edge.upperY
                y = upperY
                return .merged
            }
            guard touches(edge.upperY, lowerY) else { return .separate }
            lowerY = edge.lowerY
            return .merged
        }
        if touches(edge.upperY, upperY) {
            if touches(edge.lowerY, lowerY) { return .cancelled }
            if edge.lowerY < lowerY {
                upperY = edge.lowerY
            } else {
                upperY = lowerY
                lowerY = edge.lowerY
                winding = edge.winding
            }
            y = upperY
            return .merged
        }
        guard touches(edge.lowerY, lowerY) else { return .separate }
        if edge.upperY > upperY {
            lowerY = edge.upperY
        } else {
            lowerY = upperY
            upperY = edge.upperY
            y = upperY
            winding = edge.winding
        }
        return .merged
    }
}

// MARK: - 扫描

/// 从上往下走，按环绕数把边两两配成梯形。
private struct EdgeWalker {
    private typealias EdgePointer = UnsafeMutablePointer<AnalyticEdge>

    var skipsIntersections = false
    private let left: Fixed, right: Fixed
    private let head: EdgePointer
    /// 下一条非整数的扫描线（边的端点或交点）
    private var nextStop = Fixed.max

    init(_ edges: EdgeList, left: Fixed, right: Fixed) {
        (self.left, self.right) = (left, right)
        head = edges.link(left: left, right: right)
    }

    private mutating func stop(at y: Fixed, after current: Fixed) {
        if y > current && y < nextStop { nextStop = y }
    }

    mutating func run(top: Fixed, bottom: Fixed, into rows: inout RowAccumulator) {
        var y = max(head.pointee.next!.pointee.upperY, top)
        var edge = head.pointee.next!
        while edge.pointee.upperY <= y {
            edge.pointee.go(to: y)
            stop(at: edge.pointee.lowerY, after: y)
            edge = edge.pointee.next!
        }
        stop(at: edge.pointee.upperY, after: y)

        while true {
            var nextY = min(nextStop, (y &+ 1).ceiling)
            nextStop = .max
            var shift: Int32 = 0
            if (nextY &- y) & (.one >> 2) != 0 {
                shift = 2
                nextY = y &+ (.one >> 2)
            } else if (nextY &- y) & (.one >> 1) != 0 {
                shift = 1
            }
            let firstNew = scanBand(y, nextY, shift: shift, into: &rows)
            y = nextY
            if y >= bottom { return }
            insert(firstNew, at: y)
        }
    }

    /// 走完 y...nextY 这一带，返回还没开始的第一条边。
    private mutating func scanBand(_ y: Fixed, _ nextY: Fixed, shift: Int32, into rows: inout RowAccumulator) -> EdgePointer {
        let full = UInt8((255 &* (nextY &- y) &+ 0x8000) >> 16)
        let row = y.floorInt
        var winding: Int32 = 0
        var previousX = head.pointee.x
        var leftEdge = head, leftX = left, leftDY: Fixed = 0
        var previousRight = left.floorInt
        var edge = head.pointee.next!

        while edge.pointee.upperY <= y {
            let wasInside = winding != 0
            winding += edge.pointee.winding
            let isInside = winding != 0
            if wasInside && !isInside {
                let x = min(right, edge.pointee.x)
                edge.pointee.go(to: nextY, shift: shift)
                let crowded = full == 255 && (previousRight > leftX.floorInt || previousRight > leftEdge.pointee.x.floorInt
                    || EdgeWalker.isCrowded(edge, edge.pointee.next, before: nextY))
                var shape = Trapezoid(ul: leftX, ur: x, ll: max(left, leftEdge.pointee.x), lr: min(right, edge.pointee.x), leftDY: leftDY, rightDY: edge.pointee.dy)
                shape.add(to: &rows, y: row, full: full, isolated: !crowded)
                previousRight = max(x, edge.pointee.x).ceilingInt
            } else {
                if isInside && !wasInside {
                    leftX = max(edge.pointee.x, left)
                    leftDY = edge.pointee.dy
                    leftEdge = edge
                }
                edge.pointee.go(to: nextY, shift: shift)
            }

            let next = edge.pointee.next!
            while edge.pointee.lowerY <= nextY && edge.pointee.advance() {}
            if edge.pointee.lowerY <= nextY {
                EdgeWalker.remove(edge)
            } else {
                stop(at: edge.pointee.lowerY, after: nextY)
                if edge.pointee.x < previousX {
                    let place = EdgeWalker.lastEdge(from: edge.pointee.previous!, notRightOf: edge.pointee.x)
                    if place.pointee.next != edge {
                        EdgeWalker.remove(edge)
                        EdgeWalker.insert(edge, after: place)
                    }
                } else {
                    previousX = edge.pointee.x
                }
                if !skipsIntersections { checkCrossing(edge.pointee.previous!, edge, at: nextY) }
            }
            edge = next
        }
        if winding != 0 {
            let crowded = full == 255 && EdgeWalker.isCrowded(leftEdge.pointee.previous, leftEdge, before: nextY)
            var shape = Trapezoid(ul: leftX, ur: right, ll: max(left, leftEdge.pointee.x), lr: right, leftDY: leftDY, rightDY: 0)
            shape.add(to: &rows, y: row, full: full, isolated: !crowded)
        }
        return edge
    }

    /// 从 y 开始的新边按 x 插进活动边里。
    private mutating func insert(_ first: EdgePointer, at y: Fixed) {
        var edge = first
        if edge.pointee.upperY > y { return stop(at: edge.pointee.upperY, after: y) }
        let previous = edge.pointee.previous!
        if previous.pointee.x <= edge.pointee.x {
            while edge.pointee.upperY <= y {
                checkCrossing(edge.pointee.previous!, edge, at: y)
                stop(at: edge.pointee.lowerY, after: y)
                edge = edge.pointee.next!
            }
            return stop(at: edge.pointee.upperY, after: y)
        }
        var start = EdgeWalker.lastEdge(from: previous, notRightOf: edge.pointee.x)
        repeat {
            let next = edge.pointee.next!
            while start.pointee.next != edge && start.pointee.next!.pointee.x < edge.pointee.x { start = start.pointee.next! }
            if start.pointee.next != edge {
                EdgeWalker.remove(edge)
                EdgeWalker.insert(edge, after: start)
            }
            checkCrossing(edge.pointee.previous!, edge, at: y)
            if edge.pointee.next!.pointee.next != nil { checkCrossing(edge, edge.pointee.next!, at: y) }
            stop(at: edge.pointee.lowerY, after: y)
            start = edge
            edge = next
        } while edge.pointee.upperY <= y
        stop(at: edge.pointee.upperY, after: y)
    }

    /// 相邻两条边在下一整行内会交叉的话，先只往下走 1/4 行。
    private mutating func checkCrossing(_ a: EdgePointer, _ b: EdgePointer, at y: Fixed) {
        guard a.pointee.previous != nil else { return }
        if a.pointee.x &+ a.pointee.dx > b.pointee.x &+ b.pointee.dx { nextStop = y &+ (.one >> 2) }
    }

    /// 右边界和下一条左边界挤在同一个像素里：覆盖率要相加，不能直接写。
    private static func isCrowded(_ a: EdgePointer?, _ b: EdgePointer?, before y: Fixed) -> Bool {
        guard let a, let b else { return false }
        return b.pointee.upperY < y && a.pointee.x &+ .one >= b.pointee.x &- abs(b.pointee.dx)
    }

    private static func remove(_ edge: EdgePointer) {
        edge.pointee.previous!.pointee.next = edge.pointee.next
        edge.pointee.next!.pointee.previous = edge.pointee.previous
    }

    private static func insert(_ edge: EdgePointer, after place: EdgePointer) {
        edge.pointee.previous = place
        edge.pointee.next = place.pointee.next
        place.pointee.next!.pointee.previous = edge
        place.pointee.next = edge
    }

    private static func lastEdge(from start: EdgePointer, notRightOf x: Fixed) -> EdgePointer {
        var edge = start
        while edge.pointee.previous != nil && edge.pointee.x > x { edge = edge.pointee.previous! }
        return edge
    }
}
