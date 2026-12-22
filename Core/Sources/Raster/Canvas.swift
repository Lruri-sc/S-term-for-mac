import Basics
import CoreGraphics

/// 一块 BGRA8 预乘的位图，坐标是设备像素，左上原点、y 向下。画出来的每个像素都照 Chromium 的 GPU 光栅化取舍。
/// 只在主线程用。
public final class Canvas {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    /// 第一行第一个像素
    public let memory: UnsafeMutableRawPointer
    /// 像素值属于哪个色彩空间。各个绘制方法收的颜色一律是 sRGB，画之前先换过来
    public let colorSpace: RasterColorSpace
    private let ownsMemory: Bool
    let glyphs: GlyphCache

    /// 此刻能画到的范围
    public private(set) var clip: PixelRect
    /// 此刻画到哪里：平时是画布自己，在透明组里是一块临时图层
    private(set) var target: PixelBuffer

    /// 画面里有没有要多重采样的东西（点线、虚线、断开两处以上的线）。原版以约四分之一屏高的栅格块为单位决定，块里有一处就整块多重采样，
    /// 连直线两端的淡边也跟着变一点点。不知道就留 nil，每条线自己猜
    public var isMultisampled: Bool?
    private(set) var isInGroup = false

    /// 自己分配内存，初始全透明
    public init(width: Int, height: Int, colorSpace: RasterColorSpace = .sRGB, glyphs: GlyphCache = .shared) {
        (self.width, self.height, self.colorSpace, self.glyphs) = (max(width, 0), max(height, 0), colorSpace, glyphs)
        bytesPerRow = self.width * 4
        let count = bytesPerRow * self.height
        memory = .allocate(byteCount: max(count, 4), alignment: 64)
        memory.initializeMemory(as: UInt8.self, repeating: 0, count: count)
        ownsMemory = true
        clip = PixelRect(x: 0, y: 0, width: self.width, height: self.height)
        target = PixelBuffer(memory: memory, bytesPerRow: bytesPerRow, frame: clip)
    }

    /// 直接画在别人的内存上（IOSurface 之类），不清空也不释放。`bytesPerRow` 要是 4 的倍数
    public init(memory: UnsafeMutableRawPointer, bytesPerRow: Int, width: Int, height: Int,
                colorSpace: RasterColorSpace = .sRGB, glyphs: GlyphCache = .shared) {
        (self.width, self.height, self.colorSpace, self.glyphs) = (width, height, colorSpace, glyphs)
        self.memory = memory
        self.bytesPerRow = bytesPerRow
        ownsMemory = false
        clip = PixelRect(x: 0, y: 0, width: width, height: height)
        target = PixelBuffer(memory: memory, bytesPerRow: bytesPerRow, frame: clip)
    }

    deinit {
        if ownsMemory { memory.deallocate() }
    }

    public var bounds: PixelRect { PixelRect(x: 0, y: 0, width: width, height: height) }

    /// 颜色都经这里换成要写进内存的数值。连着画的东西多半同色，记住上一个就不用反复换算
    func paint(_ color: RGBA, opacity: Double) -> PixelBlending.Paint {
        if let last = lastPaint, last.color == color, last.opacity == opacity { return last.paint }
        let paint = PixelBlending.Paint(color, opacity: opacity, in: colorSpace)
        lastPaint = (color, opacity, paint)
        return paint
    }

    private var lastPaint: (color: RGBA, opacity: Double, paint: PixelBlending.Paint)?

    // MARK: 裁剪与图层

    /// `body` 里画的东西只落在 `rect` 和当前裁剪的公共部分；没有公共部分时不执行 `body`
    public func withClip(_ rect: PixelRect, _ body: () throws -> Void) rethrows {
        let saved = clip
        clip = clip.intersection(rect)
        defer { clip = saved }
        if !clip.isEmpty { try body() }
    }

    /// CSS 的 `opacity`：`body` 画的东西先叠成一层，再整层乘 `opacity` 盖上去，出了 `rect` 的部分切掉。
    /// `rect` 是层里各样东西登记的范围之并：文字用 `GlyphCache.visualRect`，底色用它自己的矩形。
    /// 层里只有一次绘制、而且不是文字（单独一块底色、一个渐变）时原版不建图层，要改用绘制方法自己的 `opacity` 参数；
    /// 看不见的文字（颜色全透明）也算一次绘制，所以画成图形的字符格子还是要建图层
    public func withGroup(in rect: PixelRect, opacity: Double, _ body: () throws -> Void) rethrows {
        try withClip(rect) {
            let frame = clip
            let count = frame.width * frame.height
            let layer = UnsafeMutablePointer<UInt32>.allocate(capacity: count)
            layer.initialize(repeating: 0, count: count)
            defer { layer.deallocate() }
            // 图层自成一次渲染，要不要多重采样和外面无关
            let (below, outerMultisampled, wasInGroup) = (target, isMultisampled, isInGroup)
            (target, isMultisampled, isInGroup) = (PixelBuffer(memory: UnsafeMutableRawPointer(layer), bytesPerRow: frame.width * 4, frame: frame), nil, true)
            do { defer { (target, isMultisampled, isInGroup) = (below, outerMultisampled, wasInGroup) }; try body() }
            for row in 0..<frame.height {
                PixelBlending.image(below.pixel(frame.x, frame.y + row), layer + row * frame.width, frame.width, opacity: opacity)
            }
        }
    }

    /// 正文底下垫的东西
    public enum Backdrop {
        case color(RGBA)
        /// 和本画布同样大小、左上角对齐的不透明画布
        case canvas(Canvas)
    }

    /// 清空 `rect`，画 `content`，再把背景垫到下面。
    /// 原版的正文自成一个合成层：先画在全透明的底上、存成 8 位，再盖到页面背景上，前后舍入两次，
    /// 和直接画在背景上能差一个灰阶，所以正文都要经过这里
    public func paintLayer(in rect: PixelRect, over backdrop: Backdrop, _ content: () throws -> Void) rethrows {
        try withClip(rect) {
            for y in clip.y..<clip.bottom { target.pixel(clip.x, y).update(repeating: 0, count: clip.width) }
            try content()
            for y in clip.y..<clip.bottom {
                let row = target.pixel(clip.x, y)
                switch backdrop {
                case .color(let color): PixelBlending.under(row, clip.width, background: paint(color, opacity: 1).pixel)
                case .canvas(let canvas): PixelBlending.under(row, clip.width, background: canvas.target.pixel(clip.x, y))
                }
            }
        }
    }

    // MARK: 矩形与位图

    /// 把 `rect` 恢复成全透明
    public func clear(_ rect: PixelRect) {
        let area = clip.intersection(rect)
        for y in area.y..<max(area.y, area.bottom) { target.pixel(area.x, y).update(repeating: 0, count: area.width) }
    }

    /// 整像素矩形
    public func fill(_ rect: PixelRect, _ color: RGBA, opacity: Double = 1) {
        let area = clip.intersection(rect)
        let paint = paint(color, opacity: opacity)
        guard !area.isEmpty, paint.alpha > 0 else { return }
        for y in area.y..<area.bottom { PixelBlending.fill(target.pixel(area.x, y), area.width, paint) }
    }

    /// `background-repeat: repeat` + `image-rendering: pixelated`：一个图像像素对一个设备像素，从 (originX, originY) 往四面平铺
    public func tile(_ image: Canvas, originX: Int, originY: Int, in rect: PixelRect, opacity: Double = 1) {
        let area = clip.intersection(rect)
        guard !area.isEmpty, image.width > 0, image.height > 0, opacity > 0 else { return }
        func wrapped(_ v: Int, _ n: Int) -> Int { let r = v % n; return r < 0 ? r + n : r }
        let column = wrapped(area.x - originX, image.width)
        for y in area.y..<area.bottom {
            PixelBlending.tile(target.pixel(area.x, y), image.target.pixel(0, wrapped(y - originY, image.height)), period: image.width, from: column, area.width, opacity: opacity)
        }
    }

    /// 原样拷贝 `source` 的 `rect`，左上角落在 (x, y)，不做混合
    public func copy(from source: Canvas, _ rect: PixelRect, toX x: Int, y: Int) {
        let from = rect.intersection(source.bounds)
        let area = clip.intersection(PixelRect(x: x + from.x - rect.x, y: y + from.y - rect.y, width: from.width, height: from.height))
        guard !area.isEmpty else { return }
        for row in area.y..<area.bottom {
            target.pixel(area.x, row).update(from: source.target.pixel(area.x - x + rect.x, row - y + rect.y), count: area.width)
        }
    }

    // MARK: 文字

    /// 画一串字形，(x, baseline) 是它的基线原点
    public func draw(_ run: GlyphRun, x: Double, baseline: Double, color: RGBA, opacity: Double = 1) {
        let paint = paint(color, opacity: opacity)
        guard paint.alpha > 0 else { return }
        let context = GlyphCache.Context(face: run.face, color: color, space: colorSpace)
        let origin = x + 0.5 / context.steps
        for placed in run.glyphs {
            // 横向取到 1/4 像素、纵向取到整像素，各自先加半档再向下取整
            let shifted = origin + placed.x
            let column = shifted.rounded(.down)
            guard abs(column) < 1e6, abs(baseline + placed.y) < 1e6 else { continue }
            guard let mask = glyphs.mask(placed.glyph, step: Int((shifted - column) * context.steps), context) else { continue }
            blit(mask, x: Int(column) + mask.left, y: Int((baseline + placed.y + 0.5).rounded(.down)) + mask.top, paint)
        }
    }

    private func blit(_ mask: GlyphMask, x: Int, y: Int, _ paint: PixelBlending.Paint) {
        let left = max(x, clip.x), right = min(x + mask.width, clip.right)
        let top = max(y, clip.y), bottom = min(y + mask.height, clip.bottom)
        guard left < right, top < bottom else { return }
        let first = target.pixel(left, top), source = mask.bytes + (top - y) * mask.bytesPerRow
        switch mask.format {
        case .coverage:
            PixelBlending.mask(first, stride: target.stride, source.assumingMemoryBound(to: UInt8.self) + (left - x), bytesPerRow: mask.bytesPerRow,
                               width: right - left, height: bottom - top, paint, writable: target.frame.right - left)
        case .color:
            for row in 0..<(bottom - top) {
                PixelBlending.image(first + row * target.stride, (source + row * mask.bytesPerRow).assumingMemoryBound(to: UInt32.self) + (left - x), right - left, opacity: paint.alpha)
            }
        }
    }
}

/// 用同一个字体面画的一串字形
public struct GlyphRun {
    /// 一个字形相对整串原点的位置，设备像素，y 向下
    public struct Glyph {
        public var glyph: CGGlyph
        public var x: Double
        public var y: Double

        public init(_ glyph: CGGlyph, x: Double, y: Double = 0) {
            (self.glyph, self.x, self.y) = (glyph, x, y)
        }
    }

    public var face: FontFace
    public var glyphs: [Glyph]

    public init(face: FontFace, glyphs: [Glyph]) {
        (self.face, self.glyphs) = (face, glyphs)
    }
}

/// 一块像素内存，盖住画布坐标里的 `frame`
struct PixelBuffer {
    let base: UnsafeMutablePointer<UInt32>
    let stride: Int
    let frame: PixelRect

    init(memory: UnsafeMutableRawPointer, bytesPerRow: Int, frame: PixelRect) {
        base = memory.assumingMemoryBound(to: UInt32.self)
        stride = bytesPerRow / 4
        self.frame = frame
    }

    /// 坐标必须落在 `frame` 里
    @inline(__always) func pixel(_ x: Int, _ y: Int) -> UnsafeMutablePointer<UInt32> {
        base + ((y - frame.y) * stride + x - frame.x)
    }
}
