import Basics
import simd

/// CSS 渐变。原版只用到这几种：边距延色（竖向 / 横向、硬边色标）、斜线（朝角）、盲文点（圆）、单色块。
public struct Gradient: Hashable {
    public enum Shape: Hashable {
        case toBottom, toRight, toTopRight, toBottomRight
        /// `radial-gradient(circle, …)`：圆心在正中，半径取到角上
        case circle
    }

    /// 色标位置 = 渐变线长度 × fraction + pixels 个设备像素
    public struct Stop: Hashable {
        public var color: RGBA
        public var fraction: Double
        public var pixels: Double

        public init(_ color: RGBA, fraction: Double = 0, pixels: Double = 0) {
            (self.color, self.fraction, self.pixels) = (color, fraction, pixels)
        }
    }

    public var shape: Shape
    public var stops: [Stop]

    public init(_ shape: Shape, _ stops: [Stop]) {
        (self.shape, self.stops) = (shape, stops)
    }

    /// `linear-gradient(c, c)`
    public static func solid(_ color: RGBA) -> Gradient { Gradient(.toBottom, [Stop(color)]) }

    /// 所有色标同色
    var isUniform: Bool { stops.allSatisfy { $0.color == stops[0].color } }

    /// 不透明的地方只有一种颜色时，就是那种颜色
    var onlyColor: RGBA? {
        guard let color = stops.first(where: { $0.color.a > 0 })?.color else { return nil }
        return stops.allSatisfy { $0.color.a == 0 || $0.color == color } ? color : nil
    }

    /// 和 `other` 只差颜色：形状、色标位置、哪些色标透明都一样
    func hasSameOutline(as other: Gradient) -> Bool {
        shape == other.shape && stops.count == other.stops.count && zip(stops, other.stops).allSatisfy {
            $0.fraction == $1.fraction && $0.pixels == $1.pixels && ($0.color.a == 0) == ($1.color.a == 0)
        }
    }
}

/// CSS 背景里一层 `background-repeat: no-repeat` 的渐变落在哪些像素上，取整照 Blink 的 BackgroundImageGeometry。
public struct BackgroundLayer {
    /// 真正着色的范围：左上角在整像素上，右下角可能带小数
    public let rect: DeviceRect
    /// 渐变框的大小
    let size: SIMD2<Double>
    /// `rect` 左上角在渐变框里的位置；偏移为负、左上角被切掉时才不是 0
    let phase: SIMD2<Double>

    /// `box` 是元素的边框盒，偏移和尺寸来自 background-position / background-size，都是设备像素
    public init(boxX: LayoutUnit, boxY: LayoutUnit, boxWidth: LayoutUnit, boxHeight: LayoutUnit, offsetX: LayoutUnit, offsetY: LayoutUnit, width: LayoutUnit, height: LayoutUnit) {
        let horizontal = Side(box: boxX, boxX + boxWidth, offset: offsetX, length: width)
        let vertical = Side(box: boxY, boxY + boxHeight, offset: offsetY, length: height)
        rect = DeviceRect(x: Double(horizontal.origin), y: Double(vertical.origin), width: horizontal.visible, height: vertical.visible)
        size = SIMD2(width.double, height.double)
        phase = SIMD2(horizontal.phase, vertical.phase)
    }

    /// 横竖两个方向各算各的
    private struct Side {
        var origin = 0
        var visible = 0.0
        var phase = 0.0

        init(box start: LayoutUnit, _ end: LayoutUnit, offset: LayoutUnit, length: LayoutUnit) {
            let snappedStart = LayoutUnit(start.roundInt)
            var left: LayoutUnit, right: LayoutUnit
            if offset > .zero {
                left = LayoutUnit((start + offset).roundInt)
                right = left + length
            } else {
                phase = -offset.double
                left = snappedStart
                // 盒子取整挪动了多少，Blink 会把它算进背景的偏移，宽度跟着变
                right = left + length + offset + (snappedStart - start)
            }
            (left, right) = (max(left, start), min(right, end))
            guard left < right else { return }
            origin = left.roundInt
            // 取整后变宽了的话，多出来的那一点没有内容可画
            visible = max(0, min(Double(Side.snappedLength(right - left, at: left)), length.double - phase))
        }

        /// Blink 的 SnapSizeToPixel
        private static func snappedLength(_ length: LayoutUnit, at location: LayoutUnit) -> Int {
            let fraction = LayoutUnit(raw: location.raw & 63)
            let snapped = (fraction + length).roundInt - fraction.roundInt
            return snapped == 0 && length.raw > 4 ? 1 : snapped
        }
    }
}

/// 渐变在给定尺寸上的取值。单精度、逐步照 Skia 的着色器算，硬边色标正好压着像素中心时才能分到同一边。
struct GradientRamp {
    private let direction: SIMD2<Float>
    private let start: SIMD2<Float>
    private let isCircle: Bool
    private let offsets: [Float]
    private let colors: [SIMD4<Float>]
    /// 上次落在哪个色标前面。相邻的像素多半还在那里，不用从头找
    private var next = 0

    /// `color` 给出每个色标的预乘颜色
    init(_ gradient: Gradient, size: SIMD2<Double>, color: (RGBA) -> SIMD4<Float>) {
        let size = SIMD2<Float>(size)
        let length: Float
        switch gradient.shape {
        case .toBottom: (start, direction, length) = (.zero, SIMD2(0, 1 / size.y), size.y)
        case .toRight: (start, direction, length) = (.zero, SIMD2(1 / size.x, 0), size.x)
        case .toTopRight, .toBottomRight:
            // 渐变线垂直于另一条对角线，两端对着那两个角
            let down: Float = gradient.shape == .toBottomRight ? 1 : -1
            let axis = simd_normalize(SIMD2(size.y, size.x * down))
            length = 2 * size.x * size.y / simd_length(size)
            start = size / 2 - axis * (length / 2)
            direction = axis / length
        case .circle:
            length = simd_length(size) / 2
            (start, direction) = (size / 2, SIMD2(repeating: 1 / length))
        }
        isCircle = gradient.shape == .circle
        var offsets: [Float] = []
        for stop in gradient.stops {
            let offset = Float(stop.fraction) + Float(stop.pixels) / length
            // 后面的色标不能退到前面去
            offsets.append(max(offset, offsets.last ?? offset))
        }
        (self.offsets, colors) = (offsets, gradient.stops.map { color($0.color) })
    }

    /// `p` 相对渐变框左上角。颜色之间按预乘插值
    mutating func color(at p: SIMD2<Float>) -> SIMD4<Float> {
        let v = (p - start) * direction
        // Skia 给线性渐变加了一点点偏移，免得硬边正好落在像素中心时左右摇摆
        let t = max(0, min(1, isCircle ? simd_length(v) : v.x + v.y + 0.00001))
        while next > 0, t < offsets[next - 1] { next -= 1 }
        while next < offsets.count, t >= offsets[next] { next += 1 }
        if next == offsets.count { return colors[next - 1] }
        if next == 0 { return colors[0] }
        let mix = (t - offsets[next - 1]) / (offsets[next] - offsets[next - 1])
        return colors[next - 1] + (colors[next] - colors[next - 1]) * mix
    }
}

/// 渐变逐行压成同色的段。原版的渐变都是硬边，一行没几段，成段地填比逐像素快得多。
struct GradientPattern {
    struct Span {
        let start: Int, end: Int
        let color: SIMD4<Float>
    }

    /// 边上的像素要在别的位置取色
    private(set) var ramp: GradientRamp
    private var spans: [Span] = []
    /// 每一行的段在 `spans` 里到哪为止
    private var ends: [Int] = []
    private let firstRow: Int
    /// 从左到右的渐变每行都一样，只存一行
    private let isSameInEveryRow: Bool

    /// 只算 `columns` × `rows` 里的像素，坐标相对着色范围的左上角，它在渐变框里的位置是 `phase`
    init(_ ramp: GradientRamp, _ shape: Gradient.Shape, phase: SIMD2<Double>, columns: Range<Int>, rows: Range<Int>) {
        self.ramp = ramp
        firstRow = rows.lowerBound
        isSameInEveryRow = shape == .toRight
        let first = SIMD2<Float>(phase) + 0.5
        for y in isSameInEveryRow ? rows.prefix(1) : rows {
            var start = columns.lowerBound, color = self.ramp.color(at: first + SIMD2(Float(start), Float(y)))
            if shape != .toBottom {
                for x in columns.dropFirst() {
                    let new = self.ramp.color(at: first + SIMD2(Float(x), Float(y)))
                    if new == color { continue }
                    append(start, x, color)
                    (start, color) = (x, new)
                }
            }
            append(start, columns.upperBound, color)
            ends.append(spans.count)
        }
    }

    private mutating func append(_ start: Int, _ end: Int, _ color: SIMD4<Float>) {
        if color.w > 0 { spans.append(Span(start: start, end: end, color: color)) }
    }

    /// 第 `row` 行里不透明的段
    func spans(row: Int) -> ArraySlice<Span> {
        let i = isSameInEveryRow ? 0 : row - firstRow
        return spans[(i == 0 ? 0 : ends[i - 1])..<ends[i]]
    }
}

/// 一屏盲文、斜线里反复出现的就那么一两种形状，留着不重算。
struct GradientPatternCache {
    private struct Entry {
        let gradient: Gradient
        let size: SIMD2<Double>, phase: SIMD2<Double>
        let pattern: GradientPattern
    }

    private var entries: [Entry] = []

    /// 只有一种颜色的渐变，不透明处取 1；颜色另外乘
    mutating func pattern(_ gradient: Gradient, _ layer: BackgroundLayer) -> GradientPattern {
        if let i = entries.firstIndex(where: { $0.size == layer.size && $0.phase == layer.phase && $0.gradient.hasSameOutline(as: gradient) }) {
            if i > 0 { entries.swapAt(i, i - 1) }
            return entries[max(i - 1, 0)].pattern
        }
        let ramp = GradientRamp(gradient, size: layer.size) { SIMD4(repeating: $0.a > 0 ? 1 : 0) }
        let pattern = GradientPattern(ramp, gradient.shape, phase: layer.phase, columns: 0..<Int(layer.size.x.rounded(.up)), rows: 0..<Int(layer.size.y.rounded(.up)))
        if entries.count == 16 { entries.removeLast() }
        entries.append(Entry(gradient: gradient, size: layer.size, phase: layer.phase, pattern: pattern))
        return pattern
    }

    mutating func removeAll() { entries.removeAll() }
}

/// Skia 给渐变加的 8×8 有序抖动，不超过半个灰阶，所以只有半透明的地方看得出来。
enum GradientDither {
    static let table: [Float] = (0..<64).map { i in
        let (x, y) = (i & 7, i >> 3)
        let order = (y & 1) << 5 | (x & 1) << 4 | (y & 2) << 2 | (x & 2) << 1 | (y & 4) >> 1 | (x & 4) >> 2
        // 着色器读的是 8 位的查找表，先存成字节再还原
        return ((Float(order) / 64 - 63.0 / 128 + 0.5) * 255 + 0.5).rounded(.down) / 255 - 0.5
    }

    /// `color` 预乘，0...255
    @inline(__always) static func apply(_ color: SIMD4<Float>, _ x: Int, _ y: Int) -> SIMD4<Float> {
        var result = simd_clamp(color + table[(y & 7) << 3 | x & 7], .zero, SIMD4(repeating: color.w))
        result.w = color.w
        return result
    }
}
