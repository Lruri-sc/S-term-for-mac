import Basics
import Raster

/// 画面上的一笔。带透明度的内容要先知道总共有哪几笔、各占多大地方，才能决定图层开多大
enum Stroke {
    case fill(PixelRect, RGBA)
    case gradient(BackgroundLayer, Gradient)
    /// 一截文字，连同它的装饰线、选区和高亮
    case text(TextPainter, fragment: Int, marks: TextMarks)

    func paint(on canvas: Canvas) {
        switch self {
        case .fill(let rect, let color): canvas.fill(rect, color)
        case .gradient(let layer, let gradient): canvas.fill(layer, with: gradient)
        case .text(let painter, let fragment, let marks): painter.paint(fragment, marks: marks, on: canvas)
        }
    }
}
