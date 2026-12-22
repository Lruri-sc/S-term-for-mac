import Basics
import Raster

/// 圆角矩形，设备像素。只有查找条用得着
struct RoundedBox {
    let left: Double, top: Double, right: Double, bottom: Double
    let radius: Double

    init(_ rect: PixelRect, radius: Double) {
        self.init(left: Double(rect.x), top: Double(rect.y), right: Double(rect.right), bottom: Double(rect.bottom), radius: radius)
    }

    private init(left: Double, top: Double, right: Double, bottom: Double, radius: Double) {
        (self.left, self.top, self.right, self.bottom, self.radius) = (left, top, right, bottom, radius)
    }

    func inset(by distance: Double) -> RoundedBox {
        RoundedBox(left: left + distance, top: top + distance, right: right - distance, bottom: bottom - distance, radius: max(0, radius - distance))
    }

    private var pixels: PixelRect {
        PixelRect(left: Int(left.rounded(.down)), top: Int(top.rounded(.down)), right: Int(right.rounded(.up)), bottom: Int(bottom.rounded(.up)))
    }

    /// 一个像素盖住了多少。圆弧处的算法和 Skia 的 AnalyticRRect 着色器一样：用圆的隐函数除以梯度估距离
    private func coverage(_ x: Int, _ y: Int) -> Double {
        let (px, py) = (Double(x) + 0.5, Double(y) + 0.5)
        let dx = max(left + radius - px, px - (right - radius)), dy = max(top + radius - py, py - (bottom - radius))
        var distance = min(px - left, right - px, py - top, bottom - py)
        if dx > 0, dy > 0 {
            let square = dx * dx + dy * dy
            distance = 0.5 * (radius * radius - square) / square.squareRoot()
        }
        return max(0, min(1, distance + 0.5))
    }

    func fill(on canvas: Canvas, _ color: RGBA) {
        paint(on: canvas, color) { coverage($0, $1) }
    }

    /// 贴着里侧的一圈边框
    func stroke(on canvas: Canvas, _ color: RGBA, width: Double) {
        let inner = inset(by: width)
        paint(on: canvas, color) { coverage($0, $1) * (1 - inner.coverage($0, $1)) }
    }

    private func paint(on canvas: Canvas, _ color: RGBA, coverage: (Int, Int) -> Double) {
        let area = pixels.intersection(canvas.clip)
        for y in area.y..<max(area.y, area.bottom) {
            var x = area.x
            while x < area.right {
                let value = coverage(x, y)
                var end = x + 1
                while end < area.right, coverage(end, y) == value { end += 1 }
                if value > 0 { canvas.fill(PixelRect(x: x, y: y, width: end - x, height: 1), color, opacity: value) }
                x = end
            }
        }
    }
}
