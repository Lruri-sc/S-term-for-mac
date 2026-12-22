import AppKit
import Raster

/// 窗口所在显示器的色彩空间。画面直接画成显示器自己的颜色，合成器拿去就能显示，不用再换算。
struct DisplayColorSpace: Equatable {
    /// 画的时候按它换算颜色
    let raster: RasterColorSpace
    /// 给画面打的标记：里面的数值是什么颜色
    let tag: CGColorSpace

    static let sRGB = DisplayColorSpace(raster: .sRGB, tag: CGColorSpace(name: CGColorSpace.sRGB)!)

    private init(raster: RasterColorSpace, tag: CGColorSpace) {
        (self.raster, self.tag) = (raster, tag)
    }

    init(_ screen: NSScreen?) {
        guard let space = screen?.colorSpace?.cgColorSpace, let profile = space.copyICCData() as Data? else { self = .sRGB; return }
        let raster = Self.raster(for: profile)
        self = raster.isSRGB ? .sRGB : DisplayColorSpace(raster: raster, tag: space)
    }

    static func == (a: DisplayColorSpace, b: DisplayColorSpace) -> Bool { a.raster == b.raster }

    /// 从描述文件里拟合曲线要花点时间，同一台显示器只算一次
    private static func raster(for profile: Data) -> RasterColorSpace {
        if let known = cache[profile] { return known }
        let made = RasterColorSpace(iccProfile: profile)
        cache[profile] = made
        return made
    }

    private static var cache: [Data: RasterColorSpace] = [:]
}
