import Basics
import Raster

/// 一块单独排版的文字：流式行本身，或者行里的一小块（符号格、锚定行里的一段、光标压住的字、预编辑）。
/// 坐标相对块自己的左上角，单位设备像素。
final class TextBlock {
    let text: [UInt16]
    /// 块自己的字体
    let font: InlineFont
    /// 流式行留着整形结果，换宽度时只要重新折行；别的块都是单行，用不着
    private let paragraph: InlineParagraph?
    private(set) var layout: InlineLayout
    private var width: LayoutUnit
    private let lineHeight: LayoutUnit
    /// 每一截文字摆在画布上的字形，第一次画的时候才算。inkOrigin 是算的时候块在画布上的 x
    private var ink: [[GlyphRun]?] = []
    private var inkOrigin = LayoutUnit.zero

    /// 流式行
    init(_ paragraph: InlineParagraph, font: InlineFont, width: LayoutUnit, lineHeight: LayoutUnit) {
        (self.paragraph, self.font, self.width, self.lineHeight) = (paragraph, font, width, lineHeight)
        text = paragraph.text
        layout = InlineLayout(paragraph, width: width, lineHeight: lineHeight, strut: font)
    }

    /// 不折行的单行文字
    init(_ text: [UInt16], font: InlineFont, lineHeight: LayoutUnit, centeredIn width: LayoutUnit? = nil) {
        paragraph = nil
        (self.text, self.font, self.lineHeight) = (text, font, lineHeight)
        self.width = width ?? .zero
        layout = InlineLayout(line: text, font: font, lineHeight: lineHeight, centeredIn: width)
    }

    /// 流式行换宽度。绝大多数行前后都只占一行，什么都不用动
    func reflow(width: LayoutUnit) {
        guard let paragraph, width != self.width else { return }
        self.width = width
        if layout.isUnbroken, layout.contentRight <= width { return }
        layout = InlineLayout(paragraph, width: width, lineHeight: lineHeight, strut: font)
        ink = []
    }

    // MARK: 节点里的下标和整段文字里的下标

    func blockOffset(node: Int, offset: Int) -> Int { paragraph?.paragraphOffset(node: node, offset: offset) ?? offset }
    func nodeOffset(node: Int, blockOffset: Int) -> Int { paragraph?.nodeOffset(node: node, paragraphOffset: blockOffset) ?? blockOffset }

    // MARK: 字形

    /// 第 index 截文字的字形，按块画在画布上的 x 摆好
    func glyphs(ofFragment index: Int, origin: LayoutUnit) -> [GlyphRun] {
        if ink.isEmpty || inkOrigin != origin {
            ink = Array(repeating: nil, count: layout.fragments.count)
            inkOrigin = origin
        }
        if let known = ink[index] { return known }
        let fragment = layout.fragments[index]
        let made = fragment.shape.map { $0.glyphRuns(x: origin + fragment.x, in: fragment.isHyphen ? nil : text) } ?? []
        ink[index] = made
        return made
    }
}
