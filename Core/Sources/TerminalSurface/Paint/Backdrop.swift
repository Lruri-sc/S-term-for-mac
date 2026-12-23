import Basics
import Raster

/// 正文底下的东西：窗口底色、背景色、平铺的背景图、边距延色，从下到上。
///
/// 只有一种不透明的底色时直接用颜色；别的情形先画在一张和窗口一样大的底图上，正文再盖上去。
final class Backdrop {
    struct Content: Equatable {
        var viewport: Viewport
        var colors: PageColors
        var image: BackgroundImage?
        var paddingExtension: PaddingExtension?

        func differsOnlyInPadding(from other: Content) -> Bool {
            var other = other
            other.paddingExtension = paddingExtension
            return self == other
        }

        /// 底下只有一种颜色时是哪一种
        var plainColor: RGBA? { image == nil && paddingExtension == nil && colors.background.a >= 1 ? colors.background : nil }
    }

    private var canvas: Canvas?
    private var tile: (source: BackgroundImage, canvas: Canvas)?
    private var painted: Content?

    /// 垫在 `target` 上正文底下的东西
    func backdrop(_ content: Content, for target: Canvas) -> Canvas.Backdrop {
        if let color = content.plainColor {
            (canvas, painted) = (nil, nil)                 // 退出全屏程序之后不占着这块内存
            return .color(color)
        }
        if let canvas, painted == content, canvas.matches(target) { return .canvas(canvas) }
        let reused = canvas.flatMap { $0.matches(target) ? $0 : nil }
        let page = reused ?? Canvas(width: target.width, height: target.height, colorSpace: target.colorSpace)
        if reused != nil, let painted, content.differsOnlyInPadding(from: painted) {
            // 全屏程序每一帧都可能改边上的颜色，只重画变了的那几条
            for area in [painted, content].flatMap({ $0.paddingExtension?.coverage(in: $0.viewport) ?? [] }) {
                page.withClip(area) { paint(content, on: page) }
            }
        } else {
            paint(content, on: page)
        }
        (canvas, painted) = (page, content)
        return .canvas(page)
    }

    private func paint(_ content: Content, on canvas: Canvas) {
        canvas.fill(canvas.bounds, content.colors.window)
        canvas.fill(canvas.bounds, content.colors.background)
        if let image = content.image, let tile = tileCanvas(for: image, scale: content.viewport.scale, colorSpace: canvas.colorSpace) {
            canvas.tile(tile, originX: 0, originY: 0, in: canvas.bounds)
        }
        content.paddingExtension?.paint(on: canvas, viewport: content.viewport, fallback: content.image.map { ($0.width, $0.height) })
    }

    /// 图片换到这块画布的像素上。缩放比变过的话要放大或缩小，不插值（image-rendering: pixelated）
    private func tileCanvas(for image: BackgroundImage, scale: Double, colorSpace: RasterColorSpace) -> Canvas? {
        let width = Int((image.width * scale).rounded()), height = Int((image.height * scale).rounded())
        if let tile, tile.source == image, tile.canvas.width == width, tile.canvas.height == height, tile.canvas.colorSpace == colorSpace { return tile.canvas }
        guard let original = Canvas(image.image, colorSpace: colorSpace) else { return nil }
        let canvas = original.width == width && original.height == height ? original : original.resampled(width: width, height: height)
        tile = (image, canvas)
        return canvas
    }
}

private extension Canvas {
    /// 能不能直接拷到 `other` 上
    func matches(_ other: Canvas) -> Bool { width == other.width && height == other.height && colorSpace == other.colorSpace }

    func resampled(width: Int, height: Int) -> Canvas {
        let result = Canvas(width: width, height: height, colorSpace: colorSpace)
        // 照片放大到两倍有几千万个像素，都在主线程上算
        let columns = (0..<result.width).map { min(self.width - 1, (2 * $0 + 1) * self.width / (2 * result.width)) }
        for y in 0..<result.height {
            let row = min(self.height - 1, (2 * y + 1) * self.height / (2 * result.height))
            let from = (memory + row * bytesPerRow).assumingMemoryBound(to: UInt32.self)
            let to = (result.memory + y * result.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in columns.indices { to[x] = from[columns[x]] }
        }
        return result
    }
}
