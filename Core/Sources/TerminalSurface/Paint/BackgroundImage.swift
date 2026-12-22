import CoreGraphics
import Foundation
import ImageIO

/// 配置里的背景图：从左上角起平铺，读进来那一刻一个图像像素正好是一个设备像素。
struct BackgroundImage: Equatable {
    let image: CGImage
    /// 铺出来多大，CSS px。读进来的时候就定死了，之后窗口挪到别的屏上也不变
    let width: Double
    let height: Double

    init(_ image: CGImage, devicePixelRatio: Double) {
        self.image = image
        width = Double(image.width) / devicePixelRatio
        height = Double(image.height) / devicePixelRatio
    }

    static func == (a: BackgroundImage, b: BackgroundImage) -> Bool { a.image === b.image && a.width == b.width && a.height == b.height }
}

/// 从磁盘读背景图。读文件和解码都可能慢，放到后台做，读完在主线程回调；读不出来就不回调。
public enum BackgroundImageLoader {
    public typealias Load = (_ path: String, _ completion: @escaping (CGImage) -> Void) -> Void

    public static func load(_ path: String, completion: @escaping (CGImage) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            guard let image = decode(path) else { return }
            DispatchQueue.main.async { completion(image) }
        }
    }

    /// 照片里记着的拍摄方向要转正，和浏览器一样
    public static func decode(_ path: String) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard let orientation = properties?[kCGImagePropertyOrientation] as? Int, orientation > 1 else { return image }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(image.width, image.height)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) ?? image
    }
}
