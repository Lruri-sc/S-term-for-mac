import Basics
import CoreGraphics

/// 光栅化好的字形，跨画布、跨帧共用。只在主线程访问。
public final class GlyphCache {
    public static let shared = GlyphCache()

    private struct ColorKey: Hashable {
        let place: UInt64
        /// 彩色字体里没有自带颜色的部分（如 Apple Color Emoji 的数字）用文字颜色填
        let foreground: UInt32
        let space: RasterColorSpace
    }

    /// 每个字体面对应的、光栅化时真正用的字体
    private var exactFaces: [UInt32: FontFace] = [:]
    private var extents: [UInt64: DeviceRect?] = [:]
    private var masks: [UInt64: GlyphMask?] = [:]
    private var colorMasks: [ColorKey: GlyphMask?] = [:]
    private let byteLimit: Int
    private var clock: UInt64 = 0
    let inkGaps = InkGaps()
    var patterns = GradientPatternCache()
    /// 当前占用的内存，不含字典本身
    public private(set) var byteCount = 0

    /// 超过 `byteLimit` 就淘汰最久没用的。默认 32 MB：DPR 2 下密密麻麻一屏不重样的汉字约 10 MB，留三屏的余量
    public init(byteLimit: Int = 32 << 20) {
        self.byteLimit = byteLimit
    }

    /// 装了、卸了字体之后全部丢掉。换字号不用管，旧字形自己会被挤出去
    public func removeAll() {
        exactFaces.removeAll()
        extents.removeAll()
        masks.removeAll()
        colorMasks.removeAll()
        inkGaps.removeAll()
        patterns.removeAll()
        byteCount = 0
    }

    /// 一串字形共用的部分：同一个字体面、同一种颜色
    struct Context {
        let face: FontFace
        let level: Int
        let foreground: RGBA
        let space: RasterColorSpace
        /// 一个像素里横向分几档。画轮廓的特大号字位置不取整，GPU 的顶点精度就是 1/256 像素
        let steps: Double

        init(face: FontFace, color: RGBA, space: RasterColorSpace) {
            (self.face, self.space) = (face, space)
            foreground = color
            let isOutline = !face.hasColorGlyphs && face.pixelSize >= LargeGlyph.pixelSize
            steps = isOutline ? 256 : 4
            level = isOutline || face.hasColorGlyphs ? 0 : TextGamma.level(for: color)
        }
    }

    /// `step` 是横向位置落在像素里的第几档，见 `Context.steps`。没有墨迹（空格）时返回 nil
    @inline(__always)
    func mask(_ glyph: CGGlyph, step: Int, _ context: Context) -> GlyphMask? {
        let face = context.face
        let key = UInt64(face.id) << 32 | UInt64(step) << 24 | UInt64(glyph) << 8 | UInt64(context.level)
        clock &+= 1
        if face.hasColorGlyphs { return colorMask(glyph, step: step, place: key, context) }
        if let known = masks[key] {
            known?.lastUse = clock
            return known
        }
        let made = GlyphRasterizer.rasterize(glyph, face: exactFace(face), offset: Double(step) / context.steps, level: context.level)
        reserve(made)
        masks[key] = .some(made)
        return made
    }

    private func colorMask(_ glyph: CGGlyph, step: Int, place: UInt64, _ context: Context) -> GlyphMask? {
        let key = ColorKey(place: place, foreground: context.foreground.rgb, space: context.space)
        if let known = colorMasks[key] {
            known?.lastUse = clock
            return known
        }
        let made = GlyphRasterizer.colorMask(glyph, face: exactFace(context.face), offset: Double(step) / context.steps, foreground: context.foreground)
        if let made { context.space.convert(made.bytes.assumingMemoryBound(to: UInt32.self), made.width * made.height) }
        reserve(made)
        colorMasks[key] = .some(made)
        return made
    }

    /// 原版给一段文字登记的绘制范围：文字框 `box`、字形轮廓、装饰线三者的并集，取整到像素。
    /// 字体平滑会让墨迹再溢出一点；平时照画，在透明组里则被切掉（见 `Canvas.withGroup`）
    public func visualRect(of runs: [GlyphRun], x: Double, baseline: Int, box: DeviceRect, decoration: TextDecoration? = nil) -> PixelRect {
        var ink = DeviceRect(x: 0, y: 0, width: 0, height: 0)
        for run in runs {
            for placed in run.glyphs {
                guard let extent = extent(of: placed.glyph, face: run.face) else { continue }
                ink = ink.union(DeviceRect(x: placed.x + extent.x, y: placed.y + extent.y, width: extent.width, height: extent.height))
            }
        }
        var area = box.union(DeviceRect(x: x + ink.x, y: Double(baseline) + ink.y, width: ink.width, height: ink.height))
        // 登记时装饰线按墨迹的宽度算，不是文字框的宽度
        for line in decoration?.extents(x: x, baseline: baseline, width: ink.width) ?? [] { area = area.union(line) }
        return area.enclosingPixels
    }

    private func extent(of glyph: CGGlyph, face: FontFace) -> DeviceRect? {
        let key = UInt64(face.id) << 32 | UInt64(glyph)
        if let known = extents[key] { return known }
        let made = GlyphRasterizer.extent(of: glyph, face: exactFace(face))
        extents[key] = .some(made)
        return made
    }

    private func exactFace(_ face: FontFace) -> FontFace {
        if let known = exactFaces[face.id] { return known }
        let made = GlyphRasterizer.exactCopy(of: face, size: face.pixelSize)
        exactFaces[face.id] = made
        return made
    }

    private func reserve(_ mask: GlyphMask?) {
        guard let mask else { return }
        mask.lastUse = clock
        byteCount += mask.byteCount
        if byteCount > byteLimit { evict(keeping: mask) }
    }

    /// 一次淘汰到上限的四分之三，免得每来一个新字形都要扫一遍
    private func evict(keeping newest: GlyphMask) {
        let all = masks.values.compactMap { $0 } + colorMasks.values.compactMap { $0 }
        var remaining = byteCount
        var cutoff: UInt64 = 0
        for mask in all.sorted(by: { $0.lastUse < $1.lastUse }) where remaining > byteLimit / 4 * 3 {
            remaining -= mask.byteCount
            cutoff = mask.lastUse
        }
        masks = masks.filter { $0.value.map { $0.lastUse > cutoff } ?? true }
        colorMasks = colorMasks.filter { $0.value.map { $0.lastUse > cutoff } ?? true }
        byteCount = newest.byteCount + masks.values.reduce(0) { $0 + ($1?.byteCount ?? 0) } + colorMasks.values.reduce(0) { $0 + ($1?.byteCount ?? 0) }
    }
}
