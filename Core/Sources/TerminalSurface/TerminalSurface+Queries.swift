import CoreGraphics
import CoreText
import InputLogic
import RowLayout

/// 给窗口层查询的：输入法、无障碍、查词
extension TerminalSurface {
    /// 键盘现在在哪个输入框里，插入点在哪
    public struct TextInput {
        /// 框里的文字，不含输入法正在组的那段
        public let text: [UInt16]
        /// 选中的范围；正在组字的话，起点就是那段文字该插的地方
        public let selection: Range<Int>
        /// 插入点在内容区里的位置，CSS px。输入法候选框贴着它弹
        public let caretRect: CGRect
    }

    public var textInput: TextInput {
        guard selection.focus == .findField else { return TextInput(text: [], selection: 0..<0, caretRect: hiddenCaretRect) }
        var text = find.field.text
        guard let marked = find.field.markedRange else { return TextInput(text: text, selection: find.field.selection.range, caretRect: find.caretRect) }
        text.removeSubrange(marked)
        return TextInput(text: text, selection: marked.lowerBound..<marked.lowerBound, caretRect: find.caretRect)
    }

    /// 终端的输入框是藏起来的，只有几个像素大，插入点比它还高。没在组字时浏览器报的插入点没有宽度
    var hiddenCaretRect: CGRect { CGRect(x: inputAnchor.x + 4, y: inputAnchor.y - 4, width: isComposing ? 1 : 0, height: 15) }

    /// 焦点在输入框里，能收文字。用鼠标选中了终端里的字之后不在
    public var acceptsText: Bool { selection.focus != .page }

    public var isFindFieldFocused: Bool { selection.focus == .findField }

    /// 选中的文字，和复制出去的一样
    public var selectedText: String { String(decoding: selectedUTF16, as: UTF16.self) }

    var selectedUTF16: [UInt16] {
        if selection.focus == .findField { return selection.isInFindField ? find.selectedText : [] }
        settleRows()
        return selection.copyText
    }

    /// 给辅助功能念的：查找框里的字，或者看得见的那些行
    public var accessibleText: String {
        if isFindFieldFocused { return String(decoding: find.field.text, as: UTF16.self) }
        container.layoutIfNeeded()
        return container.visibleRows.map { String(decoding: rows.rows[$0].box.text, as: UTF16.self) }.joined(separator: "\n")
    }

    // MARK: 查词

    /// 这个点上的词，画它用的字体（CSS 字号），以及第一个字的基线起点。点在空白处是 nil。
    ///
    /// 先定指针压着哪个字，再把这个字的两头各扩到词界；正好停在词界上时都算后面的词，所以指着词尾的字，
    /// 连后面的空格、标点也会带上 —— 浏览器就是这么取的
    public func word(atX x: Double, y: Double) -> (text: String, font: CTFont, baseline: CGPoint)? {
        container.layoutIfNeeded()
        guard isOverTerminal(x, y), let index = container.pointing.row(atX: x, y: y) else { return nil }
        let box = rows.rows[index].box, origin = container.origin(ofRow: index)
        guard let offset = box.textIndex(atX: x - origin.x, y: y - origin.y) else { return nil }

        let text = RowText(box.content), nodes = text.nodes.map(\.count)
        var start = 0
        let paragraph = text.paragraphCount == 1 ? 0 : nodes.indices.first { node in
            defer { if start + nodes[node] <= offset { start += nodes[node] } }
            return offset < start + nodes[node]
        } ?? 0
        let content = text.text(ofParagraph: paragraph), words = WordBoundaries(content)
        let range = words.wordStart(at: offset - start, side: .next)..<words.wordEnd(at: offset - start + 1, side: .next)
        guard !range.isEmpty, let rect = box.boundingRect(start + range.lowerBound..<start + range.upperBound), let stack = fonts.stack(styles.fontFamily) else { return nil }
        let font = stack.font(cssSize: typesetter.metrics.fontSize, scale: 1)
        return (String(decoding: content[range], as: UTF16.self), font.primaryFace.ctFont,
                CGPoint(x: (origin.x + rect.minX).rounded(), y: (origin.y + rect.minY + Double(font.metrics.ascent)).rounded()))
    }
}
