import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension Canvas {
    private static let bitmapInfo = CGBitmapInfo(rawValue: GlyphRasterizer.premultipliedBitmapInfo)

    /// 一张图片，一个图像像素对一个画布像素，颜色换到 `colorSpace`
    public convenience init?(_ image: CGImage, colorSpace: RasterColorSpace = .sRGB, glyphs: GlyphCache = .shared) {
        // 有 RGB 描述文件的先按它自己的色彩空间原样解出来，换算自己做；灰度、CMYK 之类让系统换成 sRGB
        let own = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        let profile = (own?.copyICCData() as Data?).flatMap(ICCProfile.init)
        guard image.width > 0, image.height > 0, let space = profile == nil ? CGColorSpace(name: CGColorSpace.sRGB) : own else { return nil }
        self.init(width: image.width, height: image.height, colorSpace: colorSpace, glyphs: glyphs)
        guard let context = CGContext(data: memory, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                      space: space, bitmapInfo: Canvas.bitmapInfo.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        if let conversion = colorSpace.conversion(from: profile ?? .sRGB) {
            DispatchQueue.concurrentPerform(iterations: height) { y in
                conversion((memory + y * bytesPerRow).assumingMemoryBound(to: UInt32.self), width)
            }
        }
    }

    /// 当前内容的一份拷贝
    public func makeImage() -> CGImage? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes: memory, count: bytesPerRow * height) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: space,
                       bitmapInfo: Canvas.bitmapInfo, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    public func pngData() -> Data? {
        guard let image = makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
