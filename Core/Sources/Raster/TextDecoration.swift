import Basics
import CoreGraphics

/// 一段文字的装饰线（CSS 的 text-decoration）。粗细和位置照 Blink 的 TextDecorationInfo，长度全是设备像素。
public struct TextDecoration {
    public enum Style { case solid, double, dotted, dashed, wavy }

    public struct Lines: OptionSet {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let underline = Lines(rawValue: 1)
        public static let overline = Lines(rawValue: 2)
        public static let lineThrough = Lines(rawValue: 4)
    }

    public var lines: Lines
    public var style: Style
    public var color: RGBA
    /// 主字体的字号
    public var fontSize: Double
    /// 主字体取整之后的 ascent，也就是文字框顶到基线的距离
    public var ascent: Int

    public init(lines: Lines, style: Style, color: RGBA, fontSize: Double, ascent: Int) {
        (self.lines, self.style, self.color, self.fontSize, self.ascent) = (lines, style, color, fontSize, ascent)
    }

    /// 各条线占的范围
    func extents(x: Double, baseline: Int, width: Double) -> [DeviceRect] {
        [Lines.underline, .overline, .lineThrough].filter(lines.contains).map { DecorationLine(self, $0, x: x, baseline: baseline, width: width).bounds }
    }

    fileprivate var thickness: Double { max(1, fontSize / 10) }

    /// 一条线相对文字框顶的位置，以及双线的另一条、波浪线的中线再偏多少
    fileprivate func offsets(of line: Lines) -> (top: Double, double: Double, wavy: Double) {
        switch line {
        case .underline:
            // 紧贴着字，隔半个线宽，至少一个像素
            return ((Double(ascent) + max(1, (thickness / 2).rounded(.up))).rounded(.towardZero), thickness + 1, thickness + 1)
        case .overline:
            return (-thickness.rounded(.down), -(thickness + 1), -(thickness + 1))
        default:
            return (2 * Double(ascent) / 3 - thickness / 2, (thickness + 1).rounded(.down), 0)
        }
    }
}

extension TextDecoration {
    /// 线是断开让出 `c` 下伸的笔画，还是直接穿过去（汉字、假名、谚文、表情、斜杠、下划线都直接穿过去）。
    /// 传给 `drawLinesUnderText` 的字形要先按它筛过
    public static func skipsInk(of c: UInt32) -> Bool {
        if c < 0x2c7 { return c != 0x2f && c != 0x5c && c != 0x5f }
        if solidSymbols.contains(c) || Unicode.Scalar(c)?.properties.isEmojiPresentation == true { return false }
        return !solidRanges.contains { $0.contains(c) }
    }

    /// 取自 Blink 的 kIsCjkIdeographOrSymbolArray，加上会出现在表情组合序列里的符号
    private static let solidSymbols: Set<UInt32> = [
        0x2c7, 0x2ca, 0x2cb, 0x2d9, 0x2020, 0x2021, 0x2030, 0x203b, 0x203c, 0x2042, 0x2047, 0x2048, 0x2049, 0x2051, 0x20dd, 0x20de, 0x2100, 0x2103,
        0x2105, 0x2109, 0x210a, 0x2113, 0x2116, 0x2121, 0x212b, 0x213b, 0x2150, 0x2151, 0x2152, 0x217f, 0x2189, 0x2307, 0x2312, 0x23ce, 0x2423,
        0x25a0, 0x25a1, 0x25a2, 0x25aa, 0x25ab, 0x25b1, 0x25b2, 0x25b3, 0x25b6, 0x25b7, 0x25bc, 0x25bd, 0x25c0, 0x25c1, 0x25c6, 0x25c7, 0x25c9,
        0x25cb, 0x25cc, 0x25ef, 0x2605, 0x2606, 0x260e, 0x2616, 0x2617, 0x26a0, 0x2713, 0x271a, 0x273f, 0x2740, 0x2756, 0x2763, 0x2b1a, 0xfe10,
        0xfe11, 0xfe12, 0xfe19, 0xff1d, 0x1f100, 0x1f200, 0x1f237, 0x1f32c, 0x1f336, 0x1f37d, 0x1f43f, 0x1f54f, 0x1f93b, 0x1f946,
        0x2194, 0x2195, 0x261d, 0x2620, 0x2640, 0x2642, 0x2695, 0x2696, 0x26a7, 0x26d3, 0x26f9, 0x2708, 0x270c, 0x270d, 0x2744, 0x2764, 0x27a1,
        0x1f3cb, 0x1f3cc, 0x1f3f3, 0x1f441, 0x1f574, 0x1f575, 0x1f590, 0x1f5e8
    ]

    /// 取自 Blink 的 kIsCjkIdeographOrSymbolRanges，加上谚文和线形文字 B 的几个区块
    private static let solidRanges: [ClosedRange<UInt32>] = [
        0x1100...0x11ff, 0x2156...0x215a, 0x2160...0x216b, 0x2170...0x217b, 0x23be...0x23cc, 0x2460...0x2492, 0x249c...0x24ff, 0x25ce...0x25d3,
        0x25e2...0x25e6, 0x2600...0x2603, 0x2660...0x266f, 0x2672...0x267d, 0x2776...0x277f, 0x2e80...0x2fdf, 0x2ff0...0x302d, 0x3031...0x318f,
        0x3190...0x31bf, 0x31c0...0x31ef, 0x3200...0x33ff, 0x3400...0x4dff, 0x4e00...0x9fff, 0xa960...0xa97f, 0xac00...0xd7ff, 0xf860...0xf862,
        0xf900...0xfaff, 0xfe30...0xfe6f, 0xff00...0xff0c, 0xff0e...0xff1a, 0xff1f...0xffef, 0x10080...0x100ff, 0x16fe0...0x18aff,
        0x1b000...0x1b12f, 0x1b170...0x1b2ff, 0x1f110...0x1f129, 0x1f130...0x1f149, 0x1f150...0x1f169, 0x1f170...0x1f189, 0x1f202...0x1f219,
        0x1f21b...0x1f22e, 0x1f230...0x1f231, 0x1f23b...0x1f24f, 0x1f252...0x1f2ff, 0x1f321...0x1f32a, 0x1f394...0x1f39f, 0x1f3cd...0x1f3ce,
        0x1f3d4...0x1f3df, 0x1f3f1...0x1f3f2, 0x1f3f5...0x1f3f7, 0x1f4fd...0x1f4fe, 0x1f53e...0x1f54a, 0x1f568...0x1f573, 0x1f576...0x1f579,
        0x1f57b...0x1f58f, 0x1f591...0x1f594, 0x1f597...0x1f5a3, 0x1f5a5...0x1f5e7, 0x1f5e9...0x1f5fa, 0x1f650...0x1f67f, 0x1f6c6...0x1f6cb,
        0x1f6cd...0x1f6cf, 0x1f6d3...0x1f6d4, 0x1f6d9...0x1f6db, 0x1f6e0...0x1f6ea, 0x1f6ed...0x1f6f3, 0x1f6fd...0x1f6ff, 0x1f900...0x1f90b,
        0x1fac9...0x1facc, 0x20000...0x2ffff
    ]
}

extension Canvas {
    /// 下划线和上划线，在文字之前画。(x, baseline) 是这段文字的原点，`width` 是文字框的宽度；
    /// 碰到 `runs`（原点相同）的墨迹会断开，不该断开的字符事先用 `TextDecoration.skipsInk` 筛掉
    public func drawLinesUnderText(_ decoration: TextDecoration, x: Double, baseline: Int, width: Double, avoiding runs: [GlyphRun], opacity: Double = 1) {
        // 前一条线抠掉的地方，后一条线也画不进去
        var holes: [PixelRect] = []
        for kind in [TextDecoration.Lines.underline, .overline] where decoration.lines.contains(kind) {
            let line = DecorationLine(decoration, kind, x: x, baseline: baseline, width: width)
            holes += line.holes(around: runs, baseline: baseline, gaps: glyphs.inkGaps)
            draw(line, holes: holes, color: decoration.color, opacity: opacity)
        }
    }

    /// 删除线，在文字之后画
    public func drawLineThroughText(_ decoration: TextDecoration, x: Double, baseline: Int, width: Double, opacity: Double = 1) {
        guard decoration.lines.contains(.lineThrough) else { return }
        draw(DecorationLine(decoration, .lineThrough, x: x, baseline: baseline, width: width), holes: [], color: decoration.color, opacity: opacity)
    }

    private func draw(_ line: DecorationLine, holes: [PixelRect], color: RGBA, opacity: Double) {
        let paint = paint(color, opacity: opacity)
        guard line.rect.width > 0, paint.alpha > 0 else { return }
        switch line.style {
        case .solid, .double:
            let isMultisampled = isMultisampled(line, holes)
            fill(line.solidRects.map { SmoothRect($0, isMultisampled: isMultisampled) }, paint, holes: holes)
        case .dotted, .dashed:
            if let whole = line.undashed {
                fill([SmoothRect(whole, isMultisampled: isMultisampled(line, holes), isStroke: true)], paint, holes: holes)
            } else {
                fill(line.dashes(), paint, holes: holes)
            }
        case .wavy:
            fill(line.wave, in: SmoothRect(line.waveRect, isMultisampled: isMultisampled(line, holes)), paint, holes: holes)
        }
    }

    private func isMultisampled(_ line: DecorationLine, _ holes: [PixelRect]) -> Bool {
        // 抠掉一处靠着色器就行，两处起才动用多重采样
        if holes.lazy.filter({ !$0.intersection(line.bounds.enclosingPixels).isEmpty }).count > 1 { return true }
        // 波浪线多半成片出现，同一块里总有哪一条断开两处以上
        return isMultisampled ?? (line.style == .wavy && !isInGroup)
    }

    // MARK: 三种线各自的画法

    /// 左右对齐、互不重叠的一条或两条横线
    private func fill(_ rects: [SmoothRect], _ paint: PixelBlending.Paint, holes: [PixelRect]) {
        let color = paint.components
        forEachSpan(in: rects.map(\.area).reduce(rects[0].area) { $0.union($1) }, excluding: holes) { y, columns in
            let row = target.pixel(columns.lowerBound, y) - columns.lowerBound
            func shade(_ columns: Range<Int>) {
                for x in columns {
                    row[x] = SmoothRect.shade(rects, x, y, over: row[x]) { PixelBlending.blend(color, coverage: $0.coverage * paint.alpha, over: $1) }
                }
            }
            let core = columns.clamped(to: rects[0].core)
            let coverages = core.isEmpty ? [] : rects.compactMap { $0.coreSample(row: y)?.coverage }
            guard coverages.count == rects.count else { return shade(columns) }
            shade(columns.lowerBound..<core.lowerBound)
            for coverage in coverages where coverage > 0 { PixelBlending.fill(row + core.lowerBound, core.count, paint, coverage: coverage) }
            shade(core.upperBound..<columns.upperBound)
        }
    }

    private func fill(_ grid: SampleGrid, _ paint: PixelBlending.Paint, holes: [PixelRect]) {
        let color = paint.components
        forEachSpan(in: grid.area, excluding: holes) { y, columns in
            let row = target.pixel(columns.lowerBound, y) - columns.lowerBound
            for x in columns {
                let count = grid.count(x, y)
                // 每个采样点各存一份 8 位的混合结果，最后才取平均
                if count > 0 { row[x] = PixelBlending.resolve(PixelBlending.blend(color, coverage: paint.alpha, over: row[x]), count, over: row[x]) }
            }
        }
    }

    private func fill(_ wave: WavyTile, in rect: SmoothRect, _ paint: PixelBlending.Paint, holes: [PixelRect]) {
        // 小图是 8 位的预乘像素，再贴到画布上
        let levels = (0...4).map { PixelBlending.resolve(paint.pixel, $0, over: 0) }
        let texels = (0..<wave.width * wave.height).map { levels[wave.samples($0 % wave.width, $0 / wave.width)] }
        /// 横向重复，纵向出了小图就是空的
        func index(_ sample: SmoothRect.Sample) -> Int? {
            let u = Int(sample.u.rounded(.down)), v = Int(sample.v.rounded(.down))
            return v >= 0 && v < wave.height ? v * wave.width + (u < 0 ? u + wave.width : u % wave.width) : nil
        }
        forEachSpan(in: rect.area, excluding: holes) { y, columns in
            let row = target.pixel(columns.lowerBound, y) - columns.lowerBound
            func shade(_ columns: Range<Int>) {
                for x in columns {
                    row[x] = SmoothRect.shade(CollectionOfOne(rect), x, y, over: row[x]) { sample, below in
                        guard sample.coverage > 0, let i = index(sample), texels[i] != 0 else { return below }
                        return PixelBlending.blend(SIMD4<Double>(PixelBlending.channels(texels[i])), coverage: sample.coverage * paint.alpha, over: below)
                    }
                }
            }
            let core = columns.clamped(to: rect.core)
            guard !core.isEmpty, var sample = rect.coreSample(row: y), sample.coverage == 1 else { return shade(columns) }
            shade(columns.lowerBound..<core.lowerBound)
            sample.u += Double(core.lowerBound - rect.core.lowerBound)
            if let i = index(sample) {
                let start = i / wave.width * wave.width
                texels.withUnsafeBufferPointer {
                    PixelBlending.tile(row + core.lowerBound, $0.baseAddress! + start, period: wave.width, from: i - start, core.count, opacity: paint.alpha)
                }
            }
            shade(core.upperBound..<columns.upperBound)
        }
    }

    /// `area` 落在裁剪里的部分，逐行去掉 `holes` 之后剩下的列
    private func forEachSpan(in area: PixelRect, excluding holes: [PixelRect], _ body: (_ y: Int, _ columns: Range<Int>) -> Void) {
        let area = clip.intersection(area)
        guard !area.isEmpty else { return }
        let holes = holes.sorted { $0.x < $1.x }
        for y in area.y..<area.bottom {
            var x = area.x
            for hole in holes where y >= hole.y && y < hole.bottom && hole.right > x {
                if hole.x > x { body(y, x..<min(hole.x, area.right)) }
                x = hole.right
                if x >= area.right { break }
            }
            if x < area.right { body(y, x..<area.right) }
        }
    }
}

/// 一条线的几何，照 Blink 的 DecorationLinePainter
private struct DecorationLine {
    let style: TextDecoration.Style
    let rect: DeviceRect
    private let doubleOffset: Double, wavyOffset: Double

    init(_ decoration: TextDecoration, _ kind: TextDecoration.Lines, x: Double, baseline: Int, width: Double) {
        style = decoration.style
        let offsets = decoration.offsets(of: kind)
        (doubleOffset, wavyOffset) = (offsets.double, offsets.wavy)
        rect = DeviceRect(x: x, y: Double(baseline - decoration.ascent) + offsets.top, width: width, height: decoration.thickness)
    }

    private var thickness: Double { rect.height }

    // MARK: 实线和双线

    /// 纵向取到整像素，横向保留小数
    var solidRects: [DeviceRect] {
        let tops = style == .double ? [rect.y, rect.y + doubleOffset] : [rect.y]
        return tops.map { DeviceRect(x: rect.x, y: ($0 + 0.5).rounded(.down), width: rect.width, height: max(1, thickness.rounded(.down))) }
    }

    // MARK: 点线和虚线

    /// 点线、虚线走在这条整像素的横线上
    private var middle: Double { (rect.y + max(thickness / 2, 0.5)).rounded(.down) }
    private var stepWidth: Double { thickness.rounded() }

    /// 点线、虚线走的横线：两端取整，奇数宽度时落在像素中间才不会糊
    private var stroke: DeviceRect {
        let start = rect.x.rounded(.towardZero), end = rect.right.rounded(.towardZero)
        let y = middle + (stepWidth.truncatingRemainder(dividingBy: 2) == 1 ? 0.5 : 0)
        return DeviceRect(x: start, y: y - thickness / 2, width: end - start, height: thickness)
    }

    private var isRound: Bool { style == .dotted && stepWidth > 3 }

    /// 一划的长度和两划之间的空
    private var squareDash: (length: Double, gap: Double) {
        guard style == .dashed else { return (stepWidth, stepWidth) }
        return stepWidth >= 3 ? (stepWidth * 2, stepWidth) : (stepWidth * 3, stepWidth * 2)
    }

    /// 短得放不下两划时不再断开，就是一条普通的抗锯齿线
    var undashed: DeviceRect? {
        !isRound && stroke.width <= squareDash.length * 2 ? stroke : nil
    }

    func dashes() -> SampleGrid {
        let step = stepWidth, line = stroke
        let (x0, y0, y1) = (Float(line.x), Float(line.y), Float(line.bottom))
        var grid = SampleGrid(area: PixelRect(left: Int(line.x) - Int(step), top: Int(line.y) - 1, right: Int(line.right) + Int(step), bottom: Int(line.bottom) + 2))

        if isRound {
            // 粗点线画成一串圆，两头各缩进半个线宽
            let pitch = line.width < 2 * step ? 2 * step : DecorationLine.bestGap(length: line.width, dash: step, gap: step) + step - 0.01
            for x in stride(from: line.x + step / 2, through: line.right - step / 2, by: pitch) {
                grid.fillConvex(WavyTile.dot(center: SIMD2(Float(x), (y0 + y1) / 2), radius: Float(thickness / 2)))
            }
            return grid
        }

        var (length, gap) = squareDash
        if line.width <= length * 2 + gap {
            // 放不下两划一空，按比例缩
            let scale = line.width / (length * 2 + gap)
            length *= scale
            gap *= scale
        } else if style == .dashed {
            gap = DecorationLine.bestGap(length: line.width, dash: length, gap: gap)
        }
        for x in stride(from: 0, to: line.width, by: length + gap) {
            let (left, right) = (x0 + Float(x), x0 + Float(min(x + length, line.width)))
            grid.fillConvex([SIMD2(left, y0), SIMD2(right, y0), SIMD2(right, y1), SIMD2(left, y1)])
        }
        return grid
    }

    /// 微调间隔，让线正好收在一划的末尾
    private static func bestGap(length: Double, dash: Double, gap: Double) -> Double {
        let fewest = ((length + gap) / (dash + gap)).rounded(.down)
        let wide = (length - fewest * dash) / (fewest - 1), narrow = (length - (fewest + 1) * dash) / fewest
        return narrow <= 0 || abs(wide - gap) < abs(narrow - gap) ? wide : narrow
    }

    // MARK: 波浪线

    var wave: WavyTile { WavyTile.tile(thickness: thickness) }

    var waveRect: DeviceRect {
        DeviceRect(x: rect.x, y: rect.y + wavyOffset + Double(wave.top), width: rect.width, height: Double(wave.height))
    }

    // MARK: 占的范围

    var bounds: DeviceRect {
        switch style {
        case .solid: return rect
        case .double: return DeviceRect(x: rect.x, y: rect.y + min(0, doubleOffset), width: rect.width, height: thickness + abs(doubleOffset))
        case .dotted, .dashed: return DeviceRect(x: rect.x, y: middle - stepWidth / 2, width: rect.width, height: stepWidth)
        case .wavy: return waveRect
        }
    }

    /// 要从线上抠掉的整像素矩形，让开字形下伸的笔画
    func holes(around runs: [GlyphRun], baseline: Int, gaps: InkGaps) -> [PixelRect] {
        // 上下各收半像素：只蹭到一点边的不算碰到
        let top = bounds.y + 0.5, bottom = bounds.bottom - 0.5
        let margin = min(thickness, 13)
        func nearest(_ v: Double) -> Int { Int((v + 0.5).rounded(.down)) }
        return runs.flatMap { gaps.spans(in: $0, top: top - Double(baseline), bottom: bottom - Double(baseline)) }.map {
            PixelRect(left: nearest(rect.x + $0.lowerBound - margin), top: nearest(top - 1), right: nearest(rect.x + $0.upperBound + margin), bottom: nearest(bottom + 1))
        }.filter { !$0.isEmpty }
    }
}
