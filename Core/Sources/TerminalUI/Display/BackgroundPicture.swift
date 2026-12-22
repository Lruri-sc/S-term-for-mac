import AppKit
import TerminalSurface

/// 读配置里的背景图。常见格式由 ImageIO 解码；SVG 它不认，交给 AppKit 画出来。
enum BackgroundPicture {
    static func load(_ path: String, completion: @escaping (CGImage) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let image = BackgroundImageLoader.decode(path) ?? rasterized(path) else { return }
            DispatchQueue.main.async { completion(image) }
        }
    }

    /// 按图里写的尺寸画，一个单位正好是一个设备像素，和位图一样
    private static func rasterized(_ path: String) -> CGImage? {
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        let width = Int(image.size.width.rounded()), height = Int(image.size.height.rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
