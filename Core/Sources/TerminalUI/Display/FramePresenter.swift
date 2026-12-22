import AppKit
import QuartzCore
import Raster

/// 把画好的画面放到图层上。几块画面轮流用：合成器显示着一块的时候，下一帧画在另一块上；
/// 每块各自记着自己缺了哪些改动，轮到它时只补画那些。
final class FramePresenter {
    let layer = CALayer()
    private let paint: (Canvas, PixelRect) -> Void
    private var buffers: [FrameBuffer] = []
    private var front: FrameBuffer?
    private var colorSpace = DisplayColorSpace.sRGB
    private static let maximumBuffers = 3

    init(paint: @escaping (Canvas, PixelRect) -> Void) {
        self.paint = paint
        layer.isOpaque = true
        layer.anchorPoint = .zero
        layer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "contentsScale": NSNull()]
    }

    /// 返回 false：几块画面都还被合成器占着，这一帧先不画，调用方下个刷新周期再来
    func present(_ changes: [PixelRect], width: Int, height: Int, scale: CGFloat, colorSpace: DisplayColorSpace) -> Bool {
        if self.colorSpace != colorSpace || buffers.first.map({ $0.width != width || $0.height != height }) ?? true {
            self.colorSpace = colorSpace
            buffers = []
            front = nil
        }
        for buffer in buffers { changes.forEach { buffer.stale.insert($0) } }
        if let front, front.stale.isEmpty { return true }
        guard let target = nextBuffer(width: width, height: height) else { return false }

        target.draw { memory, bytesPerRow in
            let canvas = Canvas(memory: memory, bytesPerRow: bytesPerRow, width: width, height: height, colorSpace: colorSpace.raster)
            for rect in target.stale.rects { paint(canvas, rect) }
        }
        target.stale.removeAll()
        front = target

        layer.contentsScale = scale
        layer.bounds = CGRect(x: 0, y: 0, width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        layer.contents = target.surface
        return true
    }

    private func nextBuffer(width: Int, height: Int) -> FrameBuffer? {
        // 挑落后最少的空闲画面，补画的量最小
        let free = buffers.filter { $0 !== front && !$0.isInUse }
        if let freshest = free.min(by: { $0.stale.area < $1.stale.area }) { return freshest }
        guard buffers.count < Self.maximumBuffers,
              let buffer = FrameBuffer(width: width, height: height, colorSpace: colorSpace.tag) else { return nil }
        buffers.append(buffer)
        return buffer
    }
}
