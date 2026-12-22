import Basics

/// 一行内容排好之后的样子。流式行是一整块文字，里面的符号格各自又是一小块；锚定行是一串互不相干的小块。
/// 坐标相对行的左上角，单位设备像素
final class RowArrangement {
    /// 一个文本节点在哪一块文字里，那一块摆在哪里
    struct Place {
        let block: TextBlock
        /// 块里的第几个节点
        let node: Int
        /// 块的框
        let frame: LayoutRect
        /// 选区越过块的末尾时，要不要在后面多垫一格。行内块里不垫
        let extendsSelection: Bool
    }

    let content: RowContent
    let fonts: RowFonts
    let lineHeight: LayoutUnit
    /// 流式行的整块文字（空行垫的 U+00A0 也算）；锚定行没有
    let flow: TextBlock?
    /// 符号格和锚定段，按节点下标。流式文字的位置空着；图形格子的字平时看不见，用到了才排
    private var pieces: [TextBlock?]

    init(_ content: RowContent, fonts: RowFonts, width: LayoutUnit, wraps: Bool) {
        self.content = content
        self.fonts = fonts
        let typesetter = fonts.typesetter
        let lineHeight = typesetter.lineHeight(content.isCollapsed ? typesetter.collapsedLineHeight : typesetter.flowLineHeight)
        self.lineHeight = lineHeight
        let strut = fonts.strut
        switch content.layout {
        case .empty:
            pieces = [nil]
            let filler = InlineParagraph([.text(RowContent.filler, font: strut, isSpan: false, needsAccurateEnd: false)], wraps: wraps)
            flow = TextBlock(filler, font: strut, width: width, lineHeight: lineHeight)
        case .flow(let nodes):
            var pieces = [TextBlock?](repeating: nil, count: nodes.count)
            var contents: [InlineParagraph.Content] = []
            contents.reserveCapacity(nodes.count)
            for (index, node) in nodes.enumerated() {
                switch node {
                case .text(let text, let style):
                    contents.append(.text(text, font: fonts.font(style), isSpan: style != .plain, needsAccurateEnd: style.background != .unset || style.hasDecoration))
                case .symbol(let text, let style, let width, let fontSize):
                    let box = width.map(typesetter.length)
                    let block = TextBlock(text, font: fonts.font(style, size: fontSize), lineHeight: lineHeight, centeredIn: box)
                    pieces[index] = block
                    contents.append(.box(width: box ?? block.layout.contentRight))
                }
            }
            self.pieces = pieces
            flow = TextBlock(InlineParagraph(contents, wraps: wraps), font: strut, width: width, lineHeight: lineHeight)
        case .anchored(let nodes):
            flow = nil
            pieces = Array(repeating: nil, count: nodes.count)
        }
    }

    var height: LayoutUnit { flow?.layout.height ?? lineHeight }

    /// 内容的框最低到哪里；字比行距高时会伸出行的下边缘
    var contentBottom: LayoutUnit {
        guard let flow else {
            // 撑行高的那个看不见的空格也算
            return InlineLayout.Extent(font: fonts.strut, lineHeight: lineHeight).ascent + LayoutUnit(fonts.strut.descent)
        }
        guard let line = flow.layout.lines.last else { return .zero }
        return flow.layout.fragments[line.fragments].reduce(flow.layout.contentBottom) { bottom, fragment in
            symbol(fragment.node).map { max(bottom, fragment.top + $0.layout.contentBottom) } ?? bottom
        }
    }

    var nodeCount: Int { pieces.count }

    func place(of node: Int) -> Place {
        guard let flow else { return anchoredPlace(node) }
        guard let piece = pieces[node] else { return Place(block: flow, node: node, frame: .zero, extendsSelection: true) }
        // 符号格跟着折行走
        let frame = flow.layout.fragments.first { $0.node == node }?.rect ?? .zero
        return Place(block: piece, node: 0, frame: frame, extendsSelection: false)
    }

    /// 流式行里第 node 个节点是符号格的话，它里面的文字
    func symbol(_ node: Int) -> TextBlock? { flow == nil ? nil : pieces[node] }

    /// SGR 8 藏起来的字
    func isInvisible(_ node: Int) -> Bool {
        switch content.layout {
        case .empty: return false
        case .flow(let nodes): return nodes[node].style.isInvisible
        case .anchored(let nodes):
            switch nodes[node].kind {
            case .run(let style, _), .glyph(let style, _): return style.isInvisible
            case .shape: return true
            }
        }
    }

    func frame(ofAnchored node: AnchoredNode) -> LayoutRect {
        let length = fonts.typesetter.length
        return LayoutRect(x: length(node.left), y: .zero, width: length(node.width), height: node.isCell ? length(node.height) : lineHeight)
    }

    private func anchoredPlace(_ index: Int) -> Place {
        guard case .anchored(let nodes) = content.layout else { preconditionFailure("流式行走不到这里") }
        let node = nodes[index]
        let frame = frame(ofAnchored: node)
        let block = pieces[index] ?? anchoredBlock(node, frame)
        pieces[index] = block
        return Place(block: block, node: 0, frame: frame, extendsSelection: true)
    }

    private func anchoredBlock(_ node: AnchoredNode, _ frame: LayoutRect) -> TextBlock {
        switch node.kind {
        case .run(let style, let fit):
            let font: InlineFont
            switch fit {
            case .natural: font = fonts.font(style)
            case .letterSpacing(let spacing): font = fonts.font(style, letterSpacing: spacing)
            case .fontSize(let size): font = fonts.font(style, size: size)
            }
            return TextBlock(node.text, font: font, lineHeight: frame.height)
        case .glyph(let style, let fontSize):
            return TextBlock(node.text, font: fonts.font(style, size: fontSize), lineHeight: frame.height, centeredIn: frame.width)
        case .shape:
            return TextBlock(node.text, font: fonts.strut, lineHeight: frame.height)
        }
    }
}
