import Basics
import Raster

/// 一行不折行的简单文本，用随便哪个字号排。查找条、计数器这些行以外的文字用它，
/// 和正文走同一条字体选择 / 整形 / 光栅化管线。
public final class TextLine {
    private let block: TextBlock
    private let devicePixelRatio: Double

    /// fontSize 单位 CSS px
    public init(_ text: [UInt16], typesetter: RowTypesetter, fontSize: Double) {
        let font = typesetter.font(bold: false, italic: false, size: fontSize, letterSpacing: 0)
        // 行高取字自己的高度：基线就在 ascent 处，外面不用再管半行距
        block = TextBlock(text, font: font, lineHeight: LayoutUnit(font.ascent + font.descent))
        devicePixelRatio = typesetter.devicePixelRatio
    }

    /// 宽度、上下伸展，单位 CSS px
    public var width: Double { block.layout.contentRight.double / devicePixelRatio }
    public var ascent: Double { Double(block.font.ascent) / devicePixelRatio }
    public var descent: Double { Double(block.font.descent) / devicePixelRatio }

    /// 第 offset 个 UTF-16 下标之前的插入点 x
    public func caretX(_ offset: Int) -> Double {
        let fragments = block.layout.fragments
        guard let fragment = fragments.first(where: { $0.start <= offset && offset < $0.end }) ?? fragments.first(where: { $0.end == offset }), let shape = fragment.shape else { return 0 }
        return (fragment.x + .round(Double(shape.caretPosition(offset, in: block.text, midCluster: .end)))).double / devicePixelRatio
    }

    /// 离 x 最近的插入点
    public func offset(atX x: Double) -> Int {
        block.layout.caret(nearestX: .floor(x * devicePixelRatio), y: .zero, in: block.text)?.offset ?? 0
    }

    /// x、baseline 为设备像素；alpha 是整段的组透明度
    public func paint(on canvas: Canvas, x: Double, baseline: Int, color: RGBA, alpha: Double = 1) {
        let painter = TextPainter(block: block, x: LayoutUnit(x), y: LayoutUnit(baseline - block.font.ascent), color: color, decoration: nil, selectionColor: .clear, extendsSelection: false)
        let fragments = block.layout.fragments.indices
        func paintText() { for index in fragments { painter.paint(index, marks: TextMarks(), on: canvas) } }
        if alpha == 1 { return paintText() }
        canvas.withGroup(in: fragments.map { painter.extent(of: $0, marks: TextMarks()) }.reduce(PixelRect(x: 0, y: 0, width: 0, height: 0)) { $0.union($1) }, opacity: alpha, paintText)
    }
}
