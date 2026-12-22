import CoreGraphics
import Raster

/// 内容区的尺寸和缩放比，以及由它们定死的几个框。CSS px，原点在内容区左上角。
struct Viewport: Equatable {
    /// styles.css 里 body 的内边距
    static let horizontalPadding = 20.0
    static let verticalPadding = 15.0

    var width: Double
    var height: Double
    /// 一个 CSS px 等于几个设备像素
    var scale: Double

    /// 终端容器（#terminal-container）
    var container: CGRect {
        CGRect(x: Self.horizontalPadding, y: Self.verticalPadding,
               width: max(0, width - 2 * Self.horizontalPadding), height: max(0, height - 2 * Self.verticalPadding))
    }

    func devicePixels(_ length: Double) -> Int { Int((length * scale).rounded(.toNearestOrAwayFromZero)) }

    /// 指针压着的那个设备像素的左上角
    func snapped(_ point: CGPoint) -> CGPoint { CGPoint(x: (point.x * scale).rounded(.down) / scale, y: (point.y * scale).rounded(.down) / scale) }

    var pixelSize: (width: Int, height: Int) { (max(0, devicePixels(width)), max(0, devicePixels(height))) }
    var pixelBounds: PixelRect { PixelRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height) }

    var containerPixels: PixelRect {
        let box = container
        return PixelRect(left: devicePixels(box.minX), top: devicePixels(box.minY), right: devicePixels(box.maxX), bottom: devicePixels(box.maxY))
    }
}
