import Basics

/// 逐行混合的内层循环。像素是预乘 BGRA8（小端 UInt32 = 0xAARRGGBB），
/// 全部是 `src·a + dst·(1−a)` 四舍五入，和 Skia 在 GPU 上混合再写进 8 位纹理的结果一致。
/// 通道都靠移位和掩码拆合：编译器不会把逐字节的 SIMD 宽窄转换编成好代码。
enum PixelBlending {
    typealias Row = UnsafeMutablePointer<UInt32>
    /// 4 个像素
    private typealias Four = SIMD4<UInt32>

    // MARK: 一种颜色

    /// 要涂上去的颜色，已经换到画布的色彩空间，整体不透明度也乘进去了。
    struct Paint {
        /// 不透明时的像素值
        let pixel: UInt32
        /// 0...1
        let alpha: Double
        /// 非预乘的 B、G、R、A，0...255。换过色彩空间的一般不是整数
        let components: SIMD4<Double>
        /// 每一级覆盖率（1/255）对应的权重，24 位小数定点
        fileprivate let unit: UInt32

        var isOpaque: Bool { alpha == 1 }
        /// 各分量都是整数，`pixel` 没有舍掉零头
        fileprivate var isWhole: Bool { components == SIMD4<Double>(channels(pixel)) }

        init(_ color: RGBA, opacity: Double, in space: RasterColorSpace) {
            // CSS 的 rgba() 在 Blink 里把 alpha 存成 8 位，0.25 实际是 64/255
            alpha = (max(0, min(1, color.a)) * 255).rounded() / 255 * max(0, min(1, opacity))
            unit = UInt32((alpha / 255 * Double(one)).rounded())
            let rgb = space.convert(color)
            components = SIMD4(rgb.z, rgb.y, rgb.x, 255)
            pixel = pack(SIMD4<UInt32>(components.rounded(.toNearestOrAwayFromZero)))
        }
    }

    /// 带零头的颜色：分量留 8 位小数，权重只留 16 位，乘起来正好 32 位
    private struct FineSource {
        private let blue: Four, green: Four, red: Four, alpha: Four

        init(_ paint: Paint) {
            let fine = SIMD4<UInt32>((paint.components * 256).rounded(.toNearestOrAwayFromZero))
            (blue, green, red, alpha) = (Four(repeating: fine.x), Four(repeating: fine.y), Four(repeating: fine.z), Four(repeating: fine.w))
        }

        /// `weight` 是 24 位小数的定点数
        @inline(__always) func mixed(over d: Four, _ weight: Four) -> Four {
            let p = (weight &+ 128) &>> 8, q = 65536 &- p
            return channel(blue, d & 255, p, q) | channel(green, d &>> 8 & 255, p, q) &<< 8
                | channel(red, d &>> 16 & 255, p, q) &<< 16 | channel(alpha, d &>> 24, p, q) &<< 24
        }

        @inline(__always) private func channel(_ s: Four, _ d: Four, _ p: Four, _ q: Four) -> Four {
            (s &* p &+ (d &<< 8) &* q &+ 1 &<< 23) &>> 24
        }
    }

    /// 权重是 24 位小数的定点数，和 8 位的通道值相乘再加上半格进位，正好不超过 32 位
    private static let one: UInt32 = 1 << 24
    private static let half: UInt32 = 1 << 23

    /// 整段用同一个覆盖率
    static func fill(_ row: Row, _ count: Int, _ paint: Paint, coverage: Double = 1) {
        if paint.isOpaque, coverage == 1 { return row.update(repeating: paint.pixel, count: count) }
        let weight = Four(repeating: UInt32((paint.alpha * coverage * Double(one)).rounded()))
        guard paint.isWhole else {
            let source = FineSource(paint)
            return forEachFour(row, count) { below, _ in source.mixed(over: below, weight) }
        }
        let source = Four(repeating: paint.pixel)
        forEachFour(row, count) { below, _ in weighted(source, weight, below, one &- weight) }
    }

    /// 按覆盖率掩膜上色，每 8 个像素一块，整块为空就跳过。
    /// `writable` 是从 `row` 起还能安全读写的像素数（零头也按整块处理，会原样写回后面几个像素）；
    /// `coverage` 每行在 `width` 之后至少还要有 7 个能读的字节。
    static func mask(_ row: Row, stride: Int, _ coverage: UnsafePointer<UInt8>, bytesPerRow: Int, width: Int, height: Int, _ paint: Paint, writable: Int) {
        let solid = Four(repeating: paint.pixel), unit = paint.unit, isOpaque = paint.isOpaque
        let blockEnd = min(width, writable - 7)

        @inline(__always)
        func shade(_ blend: (_ below: Four, _ coverages: Four) -> Four) {
            for y in 0..<height {
                let row = row + y &* stride, coverage = coverage + y &* bytesPerRow
                var i = 0
                while i < blockEnd {
                    var block = UnsafeRawPointer(coverage + i).loadUnaligned(as: UInt64.self)
                    if width &- i < 8 { block &= (1 &<< UInt64((width &- i) &* 8)) &- 1 }
                    if block == ~0, isOpaque {
                        store(row + i, solid)
                        store(row + i + 4, solid)
                    } else if block != 0 {
                        for part in 0..<2 {
                            let four = UInt32(truncatingIfNeeded: block &>> UInt64(part &* 32))
                            if four == 0 { continue }
                            let p = row + i + part &* 4
                            store(p, blend(load(p), Four(truncatingIfNeeded: unsafeBitCast(four, to: SIMD4<UInt8>.self))))
                        }
                    }
                    i &+= 8
                }
                while i < width {
                    row[i] = coverage[i] == 255 && isOpaque ? paint.pixel : blend(Four(repeating: row[i]), Four(repeating: UInt32(coverage[i])))[0]
                    i &+= 1
                }
            }
        }

        if !paint.isWhole {
            let fine = FineSource(paint)
            shade { below, coverages in fine.mixed(over: below, coverages &* unit) }
        } else if isOpaque {
            shade { below, coverages in mixed(solid, over: below, coverages) }
        } else {
            shade { below, coverages in weighted(solid, coverages &* unit, below, one &- coverages &* unit) }
        }
    }

    /// 整段同一个预乘颜色（0...255），带渐变的抖动。`row` 指向画布这一行的第 0 列，抖动跟着画布坐标走
    static func dithered(_ row: Row, _ columns: Range<Int>, _ y: Int, _ color: SIMD4<Float>) {
        if color.w == 255, color == color.rounded(.down) { return (row + columns.lowerBound).update(repeating: pack(integers(SIMD4<Double>(color))), count: columns.count) }
        // 抖动每 8 列重复一次，分成两组、每组 4 个像素，各通道已经换成定点
        var sources = (Four.zero, Four.zero, Four.zero, Four.zero, Four.zero, Four.zero, Four.zero, Four.zero)
        for i in 0..<4 {
            let near = integers(SIMD4<Double>(GradientDither.apply(color, columns.lowerBound + i, y)) * Double(one) + Double(half))
            let far = integers(SIMD4<Double>(GradientDither.apply(color, columns.lowerBound + i + 4, y)) * Double(one) + Double(half))
            (sources.0[i], sources.1[i], sources.2[i], sources.3[i]) = (near.x, near.y, near.z, near.w)
            (sources.4[i], sources.5[i], sources.6[i], sources.7[i]) = (far.x, far.y, far.z, far.w)
        }
        let keep = one - UInt32((Double(color.w) / 255 * Double(one)).rounded())
        forEachFour(row + columns.lowerBound, columns.count) { below, i in
            let (b, g, r, a) = i & 4 == 0 ? (sources.0, sources.1, sources.2, sources.3) : (sources.4, sources.5, sources.6, sources.7)
            return joined((below & 255) &* keep &+ b, (below &>> 8 & 255) &* keep &+ g, (below &>> 16 & 255) &* keep &+ r, (below &>> 24) &* keep &+ a)
        }
    }

    // MARK: 图像

    /// 把预乘像素盖上去，整体再乘 `opacity`
    static func image(_ row: Row, _ source: UnsafePointer<UInt32>, _ count: Int, opacity: Double) {
        let opacity = max(0, min(1, opacity))
        if opacity == 1 { return over(row, source, count) }
        // 底色的权重宁可多一点点：正好一半的时候要往上进
        let scale = Four(repeating: UInt32((opacity * Double(one)).rounded())), unit = UInt32((opacity / 255 * Double(one)).rounded(.down))
        forEachFour(row, count) { below, i in
            let s = i &+ 4 <= count ? load(source + i) : Four(repeating: source[i])
            return s == .zero ? below : weighted(s, scale, below, one &- (s &>> 24) &* unit)
        }
    }

    /// `source` 是一行 `period` 个像素，从第 `column` 个起横向重复铺满
    static func tile(_ row: Row, _ source: UnsafePointer<UInt32>, period: Int, from column: Int, _ count: Int, opacity: Double) {
        var (i, column) = (0, column)
        while i < count {
            let length = min(period - column, count - i)
            image(row + i, source + column, length, opacity: opacity)
            i += length
            column = 0
        }
    }

    private static func over(_ row: Row, _ source: UnsafePointer<UInt32>, _ count: Int) {
        forEachFour(row, count) { below, i in
            covered(below, by: i &+ 4 <= count ? load(source + i) : Four(repeating: source[i]))
        }
    }

    /// 把 `background` 垫到已经画好的内容下面，就地改写成不透明的结果。
    static func under(_ content: Row, _ count: Int, background: UInt32) {
        let solid = Four(repeating: background)
        under(content, count) { _ in solid }
    }

    static func under(_ content: Row, _ count: Int, background: UnsafePointer<UInt32>) {
        under(content, count) { i in i &+ 4 <= count ? load(background + i) : Four(repeating: background[i]) }
    }

    @inline(__always)
    private static func under(_ content: Row, _ count: Int, _ background: (Int) -> Four) {
        var i = 0
        // 大片地方要么什么都没画、要么已经铺满，16 个像素一起判断
        while i &+ 16 <= count {
            let p = content + i
            let (a, b, c, d) = (load(p), load(p + 4), load(p + 8), load(p + 12))
            if a | b | c | d == .zero {
                for part in 0..<4 { store(p + part &* 4, background(i &+ part &* 4)) }
            } else if (a & b & c & d) &>> 24 != Four(repeating: 255) {
                store(p, covered(background(i), by: a))
                store(p + 4, covered(background(i &+ 4), by: b))
                store(p + 8, covered(background(i &+ 8), by: c))
                store(p + 12, covered(background(i &+ 12), by: d))
            }
            i &+= 16
        }
        while i < count {
            content[i] = covered(Four(repeating: background(i)[0]), by: Four(repeating: content[i]))[0]
            i &+= 1
        }
    }

    // MARK: 单个像素

    /// `source` 是预乘的 B、G、R、A（0...255），再乘覆盖率盖到 `d` 上。用在抗锯齿边缘这种零星像素。
    @inline(__always) static func blend(_ source: SIMD4<Double>, coverage: Double, over d: UInt32) -> UInt32 {
        let blended = source * coverage + SIMD4<Double>(channels(d)) * (1 - source.w / 255 * coverage)
        return pack(integers(blended + 0.5))
    }

    /// 多重采样的一个像素：4 个采样点各自混合、各自存成 8 位，最后取平均
    @inline(__always) static func resolve(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) -> UInt32 {
        pack((channels(a) &+ channels(b) &+ channels(c) &+ channels(d) &+ 2) &>> 2)
    }

    /// 同上，其中 `samples` 个采样点是 `new`，其余保持 `old`
    @inline(__always) static func resolve(_ new: UInt32, _ samples: Int, over old: UInt32) -> UInt32 {
        let n = UInt32(samples)
        return pack((channels(new) &* n &+ channels(old) &* (4 &- n) &+ 2) &>> 2)
    }

    @inline(__always) static func channels(_ p: UInt32) -> SIMD4<UInt32> {
        SIMD4<UInt32>(truncatingIfNeeded: unsafeBitCast(p, to: SIMD4<UInt8>.self))
    }

    /// 去掉小数。标准库的 SIMD 转换是逐格走泛型的，慢几十倍
    @inline(__always) private static func integers(_ v: SIMD4<Double>) -> SIMD4<UInt32> {
        SIMD4(UInt32(v.x), UInt32(v.y), UInt32(v.z), UInt32(v.w))
    }

    @inline(__always) static func pack(_ v: SIMD4<UInt32>) -> UInt32 {
        unsafeBitCast(SIMD4<UInt8>(truncatingIfNeeded: v), to: UInt32.self)
    }

    // MARK: 4 个像素一组

    /// 每 4 个像素换算一次，零头逐个来。`body` 拿到已有的像素和这一组从第几个开始；
    /// 算零头时 `i` 就是那一个像素，4 格都放着它，取它在组里该占的那一格
    @inline(__always)
    private static func forEachFour(_ row: Row, _ count: Int, _ body: (_ below: Four, _ i: Int) -> Four) {
        var i = 0
        while i &+ 4 <= count {
            store(row + i, body(load(row + i), i))
            i &+= 4
        }
        while i < count {
            row[i] = body(Four(repeating: row[i]), i)[i & 3]
            i &+= 1
        }
    }

    /// `s·p + d·q`，`p`、`q` 是定点的权重
    @inline(__always) private static func weighted(_ s: Four, _ p: Four, _ d: Four, _ q: Four) -> Four {
        joined((s & 255) &* p &+ (d & 255) &* q &+ half, (s &>> 8 & 255) &* p &+ (d &>> 8 & 255) &* q &+ half,
               (s &>> 16 & 255) &* p &+ (d &>> 16 & 255) &* q &+ half, (s &>> 24) &* p &+ (d &>> 24) &* q &+ half)
    }

    /// 四个通道的定点数去掉小数，拼回像素
    @inline(__always) private static func joined(_ b: Four, _ g: Four, _ r: Four, _ a: Four) -> Four {
        b &>> 24 | (g &>> 16 & 0xFF00) | (r &>> 8 & 0xFF_0000) | (a & 0xFF00_0000)
    }

    /// 不透明的 `s` 按 0...255 的覆盖率盖到 `d` 上，结果同 `weighted`，只是 16 位就够、快一倍
    @inline(__always) private static func mixed(_ s: Four, over d: Four, _ coverages: Four) -> Four {
        let c = unsafeBitCast(coverages | coverages &<< 16, to: SIMD8<UInt16>.self), keep = 255 &- c
        let blueRed = dividedBy255(halves(s) &* c &+ halves(d) &* keep), greenAlpha = dividedBy255(halves(s &>> 8) &* c &+ halves(d &>> 8) &* keep)
        return unsafeBitCast(blueRed, to: Four.self) | unsafeBitCast(greenAlpha, to: Four.self) &<< 8
    }

    /// 预乘的 `s` 盖到 `d` 上
    @inline(__always) private static func covered(_ d: Four, by s: Four) -> Four {
        let alphas = s &>> 24
        let keep = 255 &- unsafeBitCast(alphas | alphas &<< 16, to: SIMD8<UInt16>.self)
        let blueRed = halves(s) &+ dividedBy255(halves(d) &* keep), greenAlpha = halves(s &>> 8) &+ dividedBy255(halves(d &>> 8) &* keep)
        return unsafeBitCast(blueRed, to: Four.self) | unsafeBitCast(greenAlpha, to: Four.self) &<< 8
    }

    /// 每个像素的第 0、2 字节，各占 16 位
    @inline(__always) private static func halves(_ p: Four) -> SIMD8<UInt16> { unsafeBitCast(p & 0x00FF_00FF, to: SIMD8<UInt16>.self) }

    /// t / 255 四舍五入，t ≤ 255 · 255
    @inline(__always) private static func dividedBy255(_ t: SIMD8<UInt16>) -> SIMD8<UInt16> {
        let t = t &+ 128
        return (t &+ (t &>> 8)) &>> 8
    }

    @inline(__always) private static func load(_ p: UnsafePointer<UInt32>) -> Four { UnsafeRawPointer(p).loadUnaligned(as: Four.self) }
    @inline(__always) private static func store(_ p: Row, _ v: Four) { UnsafeMutableRawPointer(p).storeBytes(of: v, as: Four.self) }
}
