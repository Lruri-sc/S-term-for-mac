import simd

/// 4 倍多重采样的点位图：每个像素固定 4 个采样点，记下哪几个落在图形里。
/// Chromium 的 GPU 光栅化画点线、虚线、波浪线和特大号的字都这样定覆盖率，不算面积。
struct SampleGrid {
    let area: PixelRect
    /// 每像素一个字节，低 4 位各代表一个采样点
    private(set) var bits: [UInt8]

    /// 从上到下第 i 个采样点的横向位置；纵向是 1/8 + i/4
    private static let columns: [Float] = [0.375, 0.875, 0.125, 0.625]

    /// GPU 先把顶点吸到 1/256 像素上再光栅化
    static func snapped(_ p: SIMD2<Float>) -> SIMD2<Float> { (p * 256).rounded(.toNearestOrAwayFromZero) / 256 }

    init(area: PixelRect) {
        self.area = area
        bits = [UInt8](repeating: 0, count: max(0, area.width) * max(0, area.height))
    }

    /// (x, y) 处被盖住的采样点个数，坐标必须落在 `area` 里
    @inline(__always) func count(_ x: Int, _ y: Int) -> Int {
        bits[(y - area.y) * area.width + x - area.x].nonzeroBitCount
    }

    /// 凸多边形，顶点顺序不限方向
    mutating func fillConvex(_ polygon: [SIMD2<Float>]) {
        let points = polygon.map(SampleGrid.snapped)
        guard var top = points.first?.y else { return }
        var bottom = top
        for p in points { top = min(top, p.y); bottom = max(bottom, p.y) }
        for line in lines(from: top, to: bottom) {
            let y = height(of: line)
            var (left, right) = (Float.infinity, -Float.infinity)
            var a = points[points.count - 1]
            for b in points {
                if (a.y <= y) != (b.y <= y) {
                    let x = a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y)
                    left = min(left, x)
                    right = max(right, x)
                }
                a = b
            }
            if left < right { cover(line, from: left, to: right) }
        }
    }

    /// 任意轮廓，按非零环绕填充；每个轮廓的边要首尾相接绕回起点
    mutating func fill(_ edges: [(SIMD2<Float>, SIMD2<Float>)]) {
        var crossings: [(line: Int, x: Float, winding: Int)] = []
        for edge in edges {
            let a = SampleGrid.snapped(edge.0), b = SampleGrid.snapped(edge.1)
            for line in lines(from: min(a.y, b.y), to: max(a.y, b.y)) {
                crossings.append((line, a.x + (height(of: line) - a.y) * (b.x - a.x) / (b.y - a.y), a.y < b.y ? 1 : -1))
            }
        }
        crossings.sort { ($0.line, $0.x) < ($1.line, $1.x) }
        var winding = 0
        var start: Float = 0
        for crossing in crossings {
            if winding == 0 { start = crossing.x }
            winding += crossing.winding
            if winding == 0 { cover(crossing.line, from: start, to: crossing.x) }
        }
    }

    // MARK: 采样行

    /// 纵坐标落在 [top, bottom) 里的采样行，一个像素有 4 行
    private func lines(from top: Float, to bottom: Float) -> Range<Int> {
        func first(_ y: Float) -> Int {
            Int(max(0, min(Float(area.height * 4), ((y - Float(area.y) - 0.125) * 4).rounded(.up))))
        }
        let lower = first(top)
        return lower..<max(lower, first(bottom))
    }

    private func height(of line: Int) -> Float { Float(area.y) + 0.125 + Float(line) / 4 }

    private mutating func cover(_ line: Int, from left: Float, to right: Float) {
        let origin = Float(area.x) + SampleGrid.columns[line & 3]
        let first = Int(max(0, (left - origin).rounded(.up))), end = Int(min(Float(area.width), (right - origin).rounded(.up)))
        guard first < end else { return }
        let row = (line >> 2) * area.width
        for x in first..<end { bits[row + x] |= 1 << UInt8(line & 3) }
    }
}
