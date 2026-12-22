import Basics

/// 折好行、定好位置的行内内容。坐标是设备像素，相对内容块的左上角
struct InlineLayout {
    /// 一行里的一截文字，或者一个行内块
    struct Fragment {
        /// 第几个 Content
        let node: Int
        /// 整段文字里的下标
        let start: Int
        let end: Int
        let line: Int
        /// nil = 行内块
        let shape: ShapedText?
        let font: InlineFont?
        var x: LayoutUnit
        let top: LayoutUnit
        let width: LayoutUnit
        let height: LayoutUnit
        /// 断在软连字符上时补出来的连字符，不对应任何文字
        let isHyphen: Bool

        var right: LayoutUnit { x + width }
        var bottom: LayoutUnit { top + height }
        var rect: LayoutRect { LayoutRect(x: x, y: top, width: width, height: height) }
    }

    struct Line {
        let top: LayoutUnit
        let height: LayoutUnit
        /// 从左到右排
        let fragments: Range<Int>
        /// 按文字顺序的最后一截
        let lastFragment: Int?
        var bottom: LayoutUnit { top + height }
    }

    private(set) var lines: [Line] = []
    private(set) var fragments: [Fragment] = []
    private(set) var height = LayoutUnit.zero
    /// 整块内容原样放在一行里，没有动过折行的逻辑。换宽度后只要还放得下，结果就不会变
    private(set) var isUnbroken = true

    /// 基线上下各占多少
    struct Extent {
        var ascent: LayoutUnit
        var descent: LayoutUnit
        var height: LayoutUnit { ascent + descent }

        /// 字体的上下伸展加上半行距。行距比字高小时半行距是负的；除不尽的那一点给下面
        init(font: InlineFont, lineHeight: LayoutUnit) {
            let content = LayoutUnit(font.ascent + font.descent)
            let over = LayoutUnit(LayoutUnit(raw: (lineHeight - content).raw / 2).floorInt)
            ascent = LayoutUnit(font.ascent) + over
            descent = LayoutUnit(font.descent) + (lineHeight - content - over)
        }

        mutating func unite(_ other: Extent) {
            ascent = max(ascent, other.ascent)
            descent = max(descent, other.descent)
        }
    }

    /// strut 是块自己的字体：每一行至少有它撑着的高度
    init(_ paragraph: InlineParagraph, width: LayoutUnit, lineHeight: LayoutUnit, strut: InlineFont, isCentered: Bool = false) {
        let whole = LineBreaker.singleLine(of: paragraph, width: width)
        let broken = whole.map { [$0] } ?? LineBreaker.lines(of: paragraph, width: width)
        isUnbroken = whole != nil
        let strutExtent = Extent(font: strut, lineHeight: lineHeight)
        lines.reserveCapacity(broken.count)
        fragments.reserveCapacity(paragraph.contents.count + broken.count)
        for line in broken {
            // 开关标签也算：只剩一半的 span 照样把行撑到它的字体那么高
            var extent = strutExtent
            var lastFont = strut
            for item in line.items {
                guard let font = paragraph.font(of: paragraph.items[item.index].node), font !== lastFont else { continue }
                if font !== strut { extent.unite(Extent(font: font, lineHeight: lineHeight)) }
                lastFont = font
            }
            place(line, of: paragraph, extent: extent, width: width, lineHeight: lineHeight, isCentered: isCentered)
        }
    }

    /// 不折行、只有一种样式的一段文字：锚定行的每一段、符号格都是。width 是居中用的框宽，nil = 不居中。
    /// 一屏有几千段这样的文字，所以普通情形绕开 `InlineParagraph`，直接整形了事
    init(line text: [UInt16], font: InlineFont, lineHeight: LayoutUnit, centeredIn width: LayoutUnit? = nil) {
        guard !InlineParagraph.needsItems(text) else {
            let paragraph = InlineParagraph([.text(text, font: font, isSpan: false, needsAccurateEnd: false)], wraps: false)
            self.init(paragraph, width: width ?? .zero, lineHeight: lineHeight, strut: font, isCentered: width != nil)
            return
        }
        let shape = font.shape(text, 0, text.count, isRTL: false, edge: .none)
        let extent = Extent(font: font, lineHeight: lineHeight), contentWidth = shape.snappedWidth
        let fragment = Fragment(node: 0, start: 0, end: text.count, line: 0, shape: shape, font: font,
                                x: InlineLayout.indent(contentWidth, in: width), top: extent.ascent - LayoutUnit(font.ascent),
                                width: contentWidth, height: LayoutUnit(font.ascent + font.descent), isHyphen: false)
        self.init(lines: [Line(top: .zero, height: extent.height, fragments: 0..<1, lastFragment: 0)], fragments: [fragment], height: extent.height)
    }

    private init(lines: [Line], fragments: [Fragment], height: LayoutUnit) {
        (self.lines, self.fragments, self.height) = (lines, fragments, height)
    }

    /// 内容（含行尾的空格）右边缘的最大值
    var contentRight: LayoutUnit { fragments.reduce(.zero) { max($0, $1.right) } }
    /// 最后一行里文字和行内块下边缘的最大值。字比行距高时会超过 height
    var contentBottom: LayoutUnit { lines.last.map { fragments[$0.fragments].reduce(.zero) { max($0, $1.bottom) } } ?? .zero }

    /// 居中时左边空多少。内容比框宽时从左边开始往右溢出，不会两头出界
    private static func indent(_ content: LayoutUnit, in width: LayoutUnit?) -> LayoutUnit {
        width.map { max(LayoutUnit(raw: ($0 - content).raw / 2), .zero) } ?? .zero
    }

    private mutating func place(_ line: LineBreaker.Line, of paragraph: InlineParagraph, extent: Extent, width: LayoutUnit, lineHeight: LayoutUnit, isCentered: Bool) {
        let first = fragments.count
        let top = height
        var levels: [UInt8] = []
        for item in line.items {
            let source = paragraph.items[item.index]
            guard source.kind == .box || (source.kind == .text && item.end > item.start) else { continue }
            let level = item.isBidiTrailingSpaces ? 0 : source.level
            if source.kind == .box {
                fragments.append(Fragment(node: source.node, start: item.start, end: item.end, line: lines.count, shape: nil, font: nil,
                                          x: .zero, top: top, width: item.width, height: lineHeight, isHyphen: false))
            } else {
                let font = paragraph.font(of: source.node)!
                let hyphen = item.showsHyphen ? item.hyphen : nil
                let textTop = top + extent.ascent - LayoutUnit(font.ascent), textHeight = LayoutUnit(font.ascent + font.descent)
                fragments.append(Fragment(node: source.node, start: item.start, end: item.end, line: lines.count, shape: item.shape, font: font,
                                          x: .zero, top: textTop, width: item.width - (hyphen?.snappedWidth ?? .zero), height: textHeight, isHyphen: false))
                if let hyphen {
                    if paragraph.isBidi { levels.append(level) }
                    fragments.append(Fragment(node: source.node, start: item.end, end: item.end, line: lines.count, shape: hyphen, font: font,
                                              x: .zero, top: textTop, width: hyphen.snappedWidth, height: textHeight, isHyphen: true))
                }
            }
            if paragraph.isBidi { levels.append(level) }
        }
        var last = fragments.count > first ? fragments.count - 1 : nil
        if levels.contains(where: { $0 != 0 }) {
            let order = BidiParagraph.visualOrder(levels)
            last = order.firstIndex(of: order.count - 1).map { $0 + first }
            fragments.replaceSubrange(first..., with: order.map { fragments[first + $0] })
        }
        var x = InlineLayout.indent(fragments[first...].reduce(.zero) { $0 + $1.width }, in: isCentered ? width : nil)
        for i in first..<fragments.count {
            fragments[i].x = x
            x += fragments[i].width
        }
        lines.append(Line(top: top, height: extent.height, fragments: first..<fragments.count, lastFragment: last))
        height += extent.height
    }
}
