import CoreGraphics
import CoreVideo
import IOSurface
import Raster

/// 一块能直接交给窗口合成器的画面。CPU 在上面画，显示时不用再拷贝。
final class FrameBuffer {
    let surface: IOSurface
    let width: Int
    let height: Int
    /// 这块画面比最新内容落后的部分
    var stale = DirtyRegion()

    init?(width: Int, height: Int, colorSpace: CGColorSpace) {
        let bytesPerRow = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
        guard let surface = IOSurface(properties: [
            .width: width,
            .height: height,
            .bytesPerElement: 4,
            .bytesPerRow: bytesPerRow,
            .allocSize: IOSurfaceAlignProperty(kIOSurfaceAllocSize, bytesPerRow * height),
            .pixelFormat: kCVPixelFormatType_32BGRA
        ]) else { return nil }
        // 不标色彩空间的话，合成器会把数值直接当成显示器自己的颜色，广色域屏上会偏艳
        if let profile = colorSpace.copyPropertyList() { IOSurfaceSetValue(unsafeBitCast(surface, to: IOSurfaceRef.self), kIOSurfaceColorSpace, profile) }
        self.surface = surface
        self.width = width
        self.height = height
        stale.insert(PixelRect(x: 0, y: 0, width: width, height: height))
    }

    /// 合成器还在读它，这时候改内容会撕裂
    var isInUse: Bool { surface.isInUse }

    func draw(_ body: (UnsafeMutableRawPointer, _ bytesPerRow: Int) -> Void) {
        surface.lock(options: [], seed: nil)
        body(surface.baseAddress, surface.bytesPerRow)
        surface.unlock(options: [], seed: nil)
    }
}
