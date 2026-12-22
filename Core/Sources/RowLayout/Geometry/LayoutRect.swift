import Basics
import Raster

/// 排版坐标下的矩形，设备像素
struct LayoutRect: Equatable {
    var x: LayoutUnit
    var y: LayoutUnit
    var width: LayoutUnit
    var height: LayoutUnit

    static let zero = LayoutRect(x: .zero, y: .zero, width: .zero, height: .zero)

    var right: LayoutUnit { x + width }
    var bottom: LayoutUnit { y + height }
    var isEmpty: Bool { width <= .zero || height <= .zero }

    /// 贴到整像素：四条边各自四舍五入，所以宽度会随位置差一个像素（Blink 的 ToPixelSnappedRect）
    var snapped: PixelRect { PixelRect(left: x.roundInt, top: y.roundInt, right: right.roundInt, bottom: bottom.roundInt) }

    /// 往外取整到像素（Blink 的 ToEnclosingRect）
    var enclosing: PixelRect { PixelRect(left: x.floorInt, top: y.floorInt, right: right.ceilInt, bottom: bottom.ceilInt) }

    func moved(x dx: LayoutUnit, y dy: LayoutUnit) -> LayoutRect { LayoutRect(x: x + dx, y: y + dy, width: width, height: height) }

    /// 外接矩形，空的一方不算
    func union(_ other: LayoutRect) -> LayoutRect {
        if other.isEmpty { return self }
        if isEmpty { return other }
        let left = min(x, other.x), top = min(y, other.y)
        return LayoutRect(x: left, y: top, width: max(right, other.right) - left, height: max(bottom, other.bottom) - top)
    }
}

extension PixelRect {
    func outset(by d: Int) -> PixelRect { PixelRect(x: x - d, y: y - d, width: width + 2 * d, height: height + 2 * d) }

    func contains(_ other: PixelRect) -> Bool { union(other) == self }
}
