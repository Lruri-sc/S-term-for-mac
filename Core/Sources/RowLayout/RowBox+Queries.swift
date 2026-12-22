import Basics
import CoreGraphics
import Foundation
import TerminalEngine

/// 指针落在哪、文字在哪
extension RowBox {
    /// 行文本 [from, to) 的外接矩形（Range.getBoundingClientRect）
    public func boundingRect(_ range: Range<Int>) -> CGRect? {
        let text = rowText
        guard let start = text.position(of: range.lowerBound), let last = text.position(of: max(range.lowerBound, range.upperBound - 1)) else { return nil }
        // 终点按最后一个字符所在的节点定，不落到下一个节点的开头
        let end = RowPosition(node: last.node, offset: min(text.length(of: last.node), last.offset + 1))
        return arrangement.rect(from: start, to: end, lengthOf: text.length).map(typesetter.css)
    }

    /// 指针压着的那个字符的行文本下标；没压着字返回 nil（原版 textIndexAtPoint）
    public func textIndex(atX x: Double, y: Double) -> Int? {
        let text = rowText
        guard text.nodeCount > 0, let caret = caret(atX: x, y: y)?.position else { return nil }
        // 插入点在两个字之间，看指针实际在哪个字的盒子里
        for offset in [caret.offset, caret.offset - 1] where offset >= 0 && offset < text.length(of: caret.node) {
            guard let rect = arrangement.rect(of: caret.node, from: offset, to: offset + 1).map(typesetter.css) else { continue }
            if x >= rect.minX, x < rect.maxX, y >= rect.minY, y < rect.maxY { return text.starts[caret.node] + offset }
        }
        return nil
    }

    /// 指针在第几列（原版 columnFromPoint，未夹取）
    public func column(atX x: Double, y: Double, line: BufferLine?, cols: Int) -> Int {
        let columnWidth = typesetter.metrics.columnWidth
        let grid = Int((x / columnWidth).rounded(.down))
        guard let line, content.layout != .empty else { return grid }
        // 插入点在字的右半边会跳到下一个字，先按真实字形命中。框内文字也是比例字体
        if let index = textIndex(atX: x, y: y), let column = line.column(ofTextIndex: index, cols: cols) { return column }
        guard !content.isAnchored, let caret = caret(atX: x, y: y)?.position else { return grid }
        let before = rowText.index(of: caret)
        var column = 0, count = 0, cell = 0
        while cell < cols, count < before, cell < line.length {
            let width = line.width(cell)
            if width > 0 {
                count += line.textLength(cell)
                column = cell + width
            }
            cell += 1
        }
        // 行内文本右边的空白：按列宽继续数
        let right = max(typesetter.css(arrangement.contentRight), cursorRect?.maxX ?? 0, preeditRect?.maxX ?? 0)
        return x > right ? column + Int(((x - right) / columnWidth).rounded(.down)) : column
    }

    // MARK: 鼠标选字

    /// 鼠标选择用：离这个点最近的插入位置，另外说明是不是点在软折行那一行的末尾（同一个位置也是下一行的开头，双击时算哪边的词要看这个）
    public func insertionPoint(atX x: Double, y: Double) -> (position: RowPosition, isLineEnd: Bool) {
        // 锚定行里没有段的地方，插入点归到第一段的开头
        guard let caret = caret(atX: x, y: y) else { return (RowPosition(node: 0, offset: 0), false) }
        let text = RowText(content, includesFiller: true)
        let nodes = text.paragraph(of: caret.position.node)
        let offset = text.index(of: caret.position) - text.starts[nodes.lowerBound]
        return (text.position(inParagraph: nodes, offset: offset), caret.isLineEnd)
    }

    private func caret(atX x: Double, y: Double) -> RowArrangement.Caret? {
        let ratio = typesetter.devicePixelRatio
        return arrangement.caret(atX: .floor(x * ratio), y: .floor(y * ratio))
    }
}

extension BufferLine {
    /// 行文本下标 → 它落在第几列。宽字符的后半格不算
    public func column(ofTextIndex index: Int, cols: Int) -> Int? {
        var count = 0
        for x in 0..<min(cols, length) where width(x) > 0 {
            count += textLength(x)
            if index < count { return x }
        }
        return nil
    }

    /// 一格在行文本里占几个 UTF-16 单元；没写过的格子当一个空格
    fileprivate func textLength(_ x: Int) -> Int {
        if !isCombined(x) { return codepoint(x) > 0xffff ? 2 : 1 }
        var text: [UInt16] = []
        appendUTF16(x, to: &text)
        return max(text.count, 1)
    }
}
