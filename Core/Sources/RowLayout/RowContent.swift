import Basics
import CICU
import TerminalEngine

/// 一行的内容：相当于原版 `rowLayout(line)` 拼出来的 HTML，只是用数据而不是字符串表示。
/// 两行内容相等就不用重排重画。所有长度都是 CSS px，并且已经按原版写进样式时的小数位数舍入过。
public struct RowContent: Equatable {
    public enum Layout: Equatable {
        /// 空行：垫一个 U+00A0 撑高度，复制时不算内容
        case empty
        /// 自然流式（普通屏会视觉折行）
        case flow([FlowNode])
        /// 每一段钉在自己起始列的网格 x 上，段内仍是自然排版
        case anchored([AnchoredNode])
    }

    public var layout: Layout
    /// 整行每一格背景都相同时铺在行上的底色；unset = 没有
    public var background: CellColor

    public static let blank = RowContent(layout: .empty, background: .unset)
    /// 空行里垫的字，只为撑出高度
    static let filler: [UInt16] = [0xa0]

    public var isAnchored: Bool { if case .anchored = layout { return true } else { return false } }
    /// 锚定行和整行底色行把上下外边距折进行高，跨行才能无缝拼接
    public var isCollapsed: Bool { isAnchored || background != .unset }
}

/// 流式行里的一个文本节点
public enum FlowNode: Equatable {
    case text([UInt16], CellStyle)
    /// 符号格：高度锁成一个行盒、顶端对齐的行内块。width 非空 = 比格子宽，占位锁成列宽、居中、缩字号
    case symbol([UInt16], CellStyle, width: Double?, fontSize: Double?)

    public var text: [UInt16] {
        switch self { case .text(let t, _), .symbol(let t, _, _, _): return t }
    }
    public var style: CellStyle {
        switch self { case .text(_, let s), .symbol(_, let s, _, _): return s }
    }
}

/// 锚定行里的一段：文字段，或者占一个格子的图形 / 符号
public struct AnchoredNode: Equatable {
    public enum Fit: Equatable {
        case natural
        /// 收紧字距，加在每个字后面
        case letterSpacing(Double)
        case fontSize(Double)
    }

    /// 一块实心矩形，相对格子左上角
    public struct Layer: Equatable { public var x, y, width, height: Double }

    public enum Shape: Equatable {
        case layers([Layer])
        /// 圆点：直径 + 每个点外接方框的左上角
        case dots(diameter: Double, origins: [Point])
        /// 从格子一角连到对角的斜线，halfWidth 是线宽的一半
        case diagonals(rising: Bool, falling: Bool, halfWidth: Double)
        /// 什么都不画（SGR 8、空盲文），只留底色
        case none
    }

    public struct Point: Equatable { public var x, y: Double }

    public enum Kind: Equatable {
        /// 文字段：框高 = 行高，超宽时收字距或缩字号
        case run(CellStyle, Fit)
        /// 占一格的字形：居中，比格子宽时缩字号
        case glyph(CellStyle, fontSize: Double?)
        /// 几何图形。colorAlpha 只作用在图形颜色上，opacity 作用在整格（含底色）上
        case shape(Shape, foreground: CellColor, colorAlpha: Double, background: CellColor, opacity: Double)
    }

    public var column: Int
    public var columns: Int
    public var left: Double
    public var width: Double
    /// 格子高度；文字段没有写死高度，等于行高
    public var height: Double
    public var text: [UInt16]
    public var kind: Kind

    /// 占整格的（图形 / 符号），光标落在上面按网格算
    public var isCell: Bool { if case .run = kind { return false } else { return true } }
}

/// `refreshMeasureFont()` 量出来的几个全局量，单位 CSS px
public struct GridMetrics: Equatable {
    public var fontSize: Double
    public var columnWidth: Double
    public var rowHeight: Double
    public var lineBoxHeight: Double

    public init(fontSize: Double, columnWidth: Double, rowHeight: Double, lineBoxHeight: Double) {
        self.fontSize = fontSize
        self.columnWidth = columnWidth
        self.rowHeight = rowHeight
        self.lineBoxHeight = lineBoxHeight
    }
}

/// 按 CSS 字号（不乘缩放比）量一段文字的宽度，等价于 canvas 的 measureText
public protocol TextMeasuring: AnyObject {
    func measure(_ text: [UInt16], bold: Bool, italic: Bool) -> Double
}

/// 把引擎的一行变成 `RowContent`
public final class RowContentBuilder {
    /// 尺寸统一多给一点，除不尽的分数拼接时中间不透底色；远小于一个物理像素，看不出来
    private static let overdraw = 0.05
    private static let space: UInt16 = 0x20

    public var palette: Palette
    public var metrics: GridMetrics
    private let measurer: TextMeasuring

    public init(palette: Palette, metrics: GridMetrics, measurer: TextMeasuring) {
        self.palette = palette
        self.metrics = metrics
        self.measurer = measurer
    }

    /// 单个字形的自然宽度（常规体）
    public func glyphWidth(_ ch: [UInt16]) -> Double { measurer.measure(ch, bold: false, italic: false) }

    /// 若干个空格的宽度：光标停在文本之后的空白里时靠它定位
    public func spacesWidth(_ count: Int) -> Double {
        count <= 0 ? 0 : measurer.measure([UInt16](repeating: RowContentBuilder.space, count: count), bold: false, italic: false)
    }

    // MARK: - 整行

    public func content(of line: BufferLine?, cols: Int) -> RowContent {
        guard let line else { return .blank }
        let uniform = uniformBackground(line, cols: cols)
        if uniform != .unset {
            let last = lastVisibleColumn(line, cols: cols, textOnly: true)
            return RowContent(layout: last < 0 ? .empty : flow(line, last), background: uniform)
        }
        let last = lastVisibleColumn(line, cols: cols, textOnly: false)
        if last < 0 { return .blank }
        return RowContent(layout: hasGeometry(line, last) ? anchored(line, last) : flow(line, last), background: .unset)
    }

    /// 最后一个有内容的列。行尾的默认样式空格不参与渲染（重绘常把行补齐到整列宽，留着会撑出多余折行）；
    /// 带装饰线、带底色、反显的空格看得见，要算
    private func lastVisibleColumn(_ line: BufferLine, cols: Int, textOnly: Bool) -> Int {
        var x = min(cols, line.length) - 1
        while x >= 0 {
            if line.isCombined(x) { return x }
            let cp = line.codepoint(x)
            if cp != 0 && cp != 0x20 { return x }
            let a = line.attributes(x)
            if a.isUnderline || a.isStrikethrough || a.isOverline { return x }
            if !textOnly && (!a.isBgDefault || a.isInverse) { return x }
            x -= 1
        }
        return -1
    }

    /// 整行每一格背景都相同且不是默认色时返回它。这种行没有要对齐网格的东西：
    /// 底色铺在行上，文字照常流式排版
    private func uniformBackground(_ line: BufferLine, cols: Int) -> CellColor {
        if cols > line.length { return .unset }
        var color = CellColor.unset
        for x in 0..<cols {
            if hasAlignedChar(line, x) { return .unset }
            let bg = palette.colors(of: line.attributes(x)).background
            if bg == .unset { return .unset }
            if color == .unset { color = bg } else if bg != color { return .unset }
        }
        return color
    }

    /// 含制表 / 块元素字符，或带背景色（含反显）的行要锚定
    private func hasGeometry(_ line: BufferLine, _ last: Int) -> Bool {
        for x in 0...last {
            let a = line.attributes(x)
            if !a.isBgDefault || a.isInverse || hasAlignedChar(line, x) { return true }
        }
        return false
    }

    // MARK: - 字符分类

    private func hasAlignedChar(_ line: BufferLine, _ x: Int) -> Bool {
        if !line.isCombined(x) { return BlockShapes.isAligned(line.codepoint(x)) }
        return RowContentBuilder.codepoints(chars(line, x)).contains(where: BlockShapes.isAligned)
    }

    private func chars(_ line: BufferLine, _ x: Int) -> [UInt16] {
        var out: [UInt16] = []
        line.appendUTF16(x, to: &out)
        return out
    }

    /// 符号类字符：第一个码点非 ASCII，且整格里没有字母 / 数字 / 组合标记
    private static func isSymbol(_ cps: [UInt32]) -> Bool {
        guard let first = cps.first, first > 0x7f else { return false }
        return !cps.contains(where: isTextChar)
    }

    private static func isTextChar(_ cp: UInt32) -> Bool {
        // U_UPPERCASE_LETTER...U_OTHER_NUMBER（1...11）正好是 \p{L}、\p{M}、\p{N}
        let type = u_charType(Int32(bitPattern: cp))
        return type >= 1 && type <= 11
    }

    /// JS 按码点遍历字符串：孤立代理算一个码点
    static func codepoints(_ text: [UInt16]) -> [UInt32] {
        var out: [UInt32] = []
        out.reserveCapacity(text.count)
        var i = 0
        while i < text.count {
            let u = UInt32(text[i])
            if u & 0xfc00 == 0xd800, i + 1 < text.count, text[i + 1] & 0xfc00 == 0xdc00 {
                out.append(0x10000 + (u - 0xd800) << 10 + (UInt32(text[i + 1]) - 0xdc00))
                i += 2
            } else {
                out.append(u)
                i += 1
            }
        }
        return out
    }

    private enum CellClass { case text, symbol, aligned }

    /// 这一格是正文、符号还是图形字符。绝大多数格子是 ASCII，先走快路径
    private func classify(_ line: BufferLine, _ x: Int) -> CellClass {
        if !line.isCombined(x) {
            let cp = line.codepoint(x)
            if cp <= 0x7f { return .text }
            if BlockShapes.isAligned(cp) { return .aligned }
            return RowContentBuilder.isTextChar(cp) ? .text : .symbol
        }
        let cps = RowContentBuilder.codepoints(chars(line, x))
        if cps.contains(where: BlockShapes.isAligned) { return .aligned }
        // ⚠️、1️⃣ 里的 U+FE0F 算组合标记、1 算数字，可它们和别的 emoji 是一回事
        if line.width(x) == 2, cps.contains(0xfe0f) { return .symbol }
        return RowContentBuilder.isSymbol(cps) ? .symbol : .text
    }

    private func append(_ line: BufferLine, _ x: Int, to text: inout [UInt16]) {
        let before = text.count
        line.appendUTF16(x, to: &text)
        if text.count == before { text.append(RowContentBuilder.space) }      // 没写过的格子当空格
    }

    // MARK: - 流式

    private func flow(_ line: BufferLine, _ last: Int) -> RowContent.Layout {
        var nodes: [FlowNode] = []
        var run: [UInt16] = []
        var style = CellStyle.plain
        var previous: CellAttributes?
        var current = CellStyle.plain
        func flush() {
            if run.isEmpty { return }
            nodes.append(.text(run, style))
            run.removeAll(keepingCapacity: true)
        }
        for x in 0...last {
            let cols = line.width(x)
            if cols == 0 { continue }                                            // 宽字符的延续格
            let attributes = line.attributes(x)
            if attributes != previous { current = palette.style(of: attributes); previous = attributes }
            if classify(line, x) != .text {                                       // 流式行里不会有 aligned
                flush()
                nodes.append(symbol(chars(line, x), cols, current))
                continue
            }
            if current != style { flush(); style = current }
            append(line, x, to: &run)
        }
        flush()
        return nodes.isEmpty ? .empty : .flow(nodes)      // 行里只有一个落在行首的零宽字符时，什么也排不出来
    }

    private func symbol(_ ch: [UInt16], _ cols: Int, _ style: CellStyle) -> FlowNode {
        let cell = Double(cols) * metrics.columnWidth
        let natural = glyphWidth(ch)
        guard natural > cell + 0.5 else { return .symbol(ch, style, width: nil, fontSize: nil) }
        return .symbol(ch, style, width: JSNumber.rounded(cell, 2), fontSize: fittedFontSize(natural, cell))
    }

    /// 比格子宽的按比例缩字号塞进去；不用缩返回 nil
    private func fittedFontSize(_ natural: Double, _ cell: Double) -> Double? {
        natural > cell + 0.5 ? JSNumber.rounded(metrics.fontSize * cell / natural, 2) : nil
    }

    // MARK: - 锚定

    private func anchored(_ line: BufferLine, _ last: Int) -> RowContent.Layout {
        var nodes: [AnchoredNode] = []
        var text: [UInt16] = []
        var style = CellStyle.plain
        var column = 0, columns = 0
        var previous: CellAttributes?
        var current = CellStyle.plain
        func flush() {
            if columns == 0 { return }
            let box = Double(columns) * metrics.columnWidth
            nodes.append(AnchoredNode(column: column, columns: columns, left: JSNumber.rounded(Double(column) * metrics.columnWidth, 2),
                                      width: JSNumber.rounded(box, 2), height: metrics.rowHeight, text: text, kind: .run(style, fit(text, box, style))))
            text.removeAll(keepingCapacity: true)
            columns = 0
        }
        for x in 0...last {
            let cols = line.width(x)
            if cols == 0 { continue }
            let attributes = line.attributes(x)
            if attributes != previous { current = palette.style(of: attributes); previous = attributes }
            if classify(line, x) != .text {                                       // 图形字符逐格画，符号逐格居中
                flush()
                nodes.append(cell(chars(line, x), x, cols, current))
                continue
            }
            if columns == 0 || current != style { flush(); style = current; column = x }
            append(line, x, to: &text)
            columns += cols
        }
        flush()
        return .anchored(nodes)
    }

    /// 文字段有固定的宽度预算（列数 × 列宽）。超出时先收紧字距；要收得太狠（超过 1/3 列宽）
    /// 或者只有一个字，就退而缩字号。量的时候用这段自己的粗细和斜体
    private func fit(_ text: [UInt16], _ box: Double, _ style: CellStyle) -> AnchoredNode.Fit {
        let natural = measurer.measure(text, bold: style.isBold, italic: style.isItalic)
        if natural <= box + 0.5 { return .natural }
        let glyphs = RowContentBuilder.codepointCount(text)
        if glyphs > 1 {
            let spacing = (box - natural) / Double(glyphs - 1)
            if -spacing <= metrics.columnWidth / 3 { return .letterSpacing(JSNumber.rounded(spacing, 2)) }
        }
        return .fontSize(JSNumber.rounded(metrics.fontSize * box / natural, 2))
    }

    /// `[...text].length`
    public static func codepointCount(_ text: [UInt16]) -> Int {
        var count = text.count
        var i = 1
        while i < text.count {
            if text[i] & 0xfc00 == 0xdc00 && text[i - 1] & 0xfc00 == 0xd800 { count -= 1; i += 1 }
            i += 1
        }
        return count
    }

    /// 占整格的图形 / 符号
    private func cell(_ ch: [UInt16], _ x: Int, _ cols: Int, _ style: CellStyle) -> AnchoredNode {
        let w = Double(cols) * metrics.columnWidth
        let h = metrics.rowHeight > 0 ? metrics.rowHeight : metrics.lineBoxHeight
        var node = AnchoredNode(column: x, columns: cols, left: JSNumber.rounded(Double(x) * metrics.columnWidth, 2), width: JSNumber.rounded(w, 2),
                                height: JSNumber.rounded(h, 2), text: ch, kind: .glyph(style, fontSize: nil))
        let fg = style.foreground == .unset ? CellColor.text : style.foreground
        let dim = style.isDim ? 0.6 : 1
        func shape(_ s: AnchoredNode.Shape, alpha: Double = 1, opacity: Double? = nil) -> AnchoredNode.Kind {
            .shape(s, foreground: fg, colorAlpha: alpha, background: style.background, opacity: opacity ?? dim)
        }
        if style.isInvisible {                                                    // SGR 8 连图形一起藏，底色保留
            node.kind = shape(.none)
            return node
        }
        let cps = RowContentBuilder.codepoints(ch)
        // 只有单个码点的格子才查形状表；带组合字符的查不到，按字形画（盲文只看第一个码点）
        let known = cps.count == 1 ? BlockShapes.shape(of: cps[0]) : (cps[0] >= 0x2800 && cps[0] <= 0x28ff ? BlockShapes.shape(of: cps[0]) : nil)
        switch known {
        case .shade(let alpha):
            // 有具体颜色时只让图形半透明；用默认文字色时整格（连底色）一起半透明，并盖掉弱化
            if case .rgb = fg { node.kind = shape(.layers(layers([.init(x: 0, y: 0, w: 1, h: 1)], w, h)), alpha: alpha) }
            else { node.kind = shape(.layers(layers([.init(x: 0, y: 0, w: 1, h: 1)], w, h)), opacity: alpha) }
        case .rects(let rects):
            node.kind = shape(.layers(layers(rects, w, h)))
        case .box(let arms):
            node.kind = shape(.layers(layers(BlockShapes.boxRects(arms, cellWidth: w, cellHeight: h, fontSize: metrics.fontSize), w, h)))
        case .braille(let bits):
            node.kind = shape(bits == 0 ? .none : dots(bits, w, h))
        case .diagonals(let list):
            node.kind = shape(.diagonals(rising: list.contains(.toTopRight), falling: list.contains(.toBottomRight),
                                         halfWidth: max(1, BlockShapes.jsRound(metrics.fontSize / 14))))
        case nil:
            node.kind = .glyph(style, fontSize: fittedFontSize(glyphWidth(ch), w))
        }
        return node
    }

    private func layers(_ rects: [BlockShapes.UnitRect], _ w: Double, _ h: Double) -> [AnchoredNode.Layer] {
        rects.map {
            AnchoredNode.Layer(x: JSNumber.rounded($0.x * w, 3), y: JSNumber.rounded($0.y * h, 3),
                               width: JSNumber.rounded($0.w * w + RowContentBuilder.overdraw, 3), height: JSNumber.rounded($0.h * h + RowContentBuilder.overdraw, 3))
        }
    }

    /// 盲文码点减 0x2800 就是位图：bit0-2 左列上三行，bit3-5 右列上三行，bit6 左列第四行，bit7 右列第四行
    private func dots(_ bits: UInt8, _ w: Double, _ h: Double) -> AnchoredNode.Shape {
        let places: [(Double, Double)] = [(0, 0), (0, 1), (0, 2), (1, 0), (1, 1), (1, 2), (0, 3), (1, 3)]
        let d = max(2, BlockShapes.jsRound(w * 0.36))
        let origins = places.indices.filter { bits & (1 << $0) != 0 }.map {
            AnchoredNode.Point(x: JSNumber.rounded((places[$0].0 + 0.5) * w / 2 - d / 2, 2), y: JSNumber.rounded((places[$0].1 + 0.5) * h / 4 - d / 2, 2))
        }
        return .dots(diameter: d, origins: origins)
    }
}
