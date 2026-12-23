import Basics
import CoreGraphics
import Foundation
import TerminalEngine

/// 光标和输入法预编辑文字画在哪。位置一律问排版结果，不按列数估：比例字体下第 n 列的字并不画在 n × 列宽 的地方
extension RowBox {
    // MARK: 找位置

    public func cursorSpot(line: BufferLine?, cursorX: Int) -> CursorSpot {
        var cx = cursorX
        let columns = line?.length ?? 0
        // 停在宽字符的后半格上：算在这个字上
        if let line, cx > 0, cx < columns, line.width(cx) == 0 { cx -= 1 }
        var chars: [UInt16] = []
        if let line, cx >= 0, cx < columns { line.appendUTF16(cx, to: &chars) }
        let builder = typesetter.builder, columnWidth = typesetter.metrics.columnWidth

        switch content.layout {
        case .empty: return CursorSpot(x: builder.spacesWidth(cx), lineTop: 0, glyph: nil)
        case .flow(let nodes):
            let prefix = line?.translateToString(trimRight: false, startCol: 0, endCol: cx).count ?? 0
            return spot(in: 0..<nodes.count, offset: prefix, chars)
        case .anchored(let nodes):
            // 光标落在文字段里就跟着字走；落在图形格子上、或者前面紧挨的是图形格子，才按网格算
            var before: Int?
            for (index, node) in nodes.enumerated() {
                let end = node.column + node.columns
                if cx >= node.column, cx < end {
                    if node.isCell { return CursorSpot(x: Double(node.column) * columnWidth, lineTop: 0, glyph: nil) }
                    let prefix = line?.translateToString(trimRight: false, startCol: node.column, endCol: cx).count ?? 0
                    return spot(in: index..<index + 1, offset: prefix, chars)
                }
                if end <= cx, before.map({ node.column > nodes[$0].column }) ?? true { before = index }
            }
            if let before, !nodes[before].isCell {
                let node = nodes[before], end = node.column + node.columns
                let length = line?.translateToString(trimRight: false, startCol: node.column, endCol: end).count ?? 0
                return spot(in: before..<before + 1, offset: length + cx - end, chars)
            }
            return CursorSpot(x: Double(cx) * columnWidth, lineTop: 0, glyph: nil)
        }
    }

    /// 定位到一段文字（整行，或锚定行里的一段）里的第 offset 个字符
    private func spot(in nodes: Range<Int>, offset: Int, _ chars: [UInt16]) -> CursorSpot {
        let text = rowText
        let index = text.starts[nodes.lowerBound] + offset
        if index < text.starts[nodes.upperBound], let position = text.position(of: index) {
            let isWhole = !chars.isEmpty && text.text[index...].starts(with: chars)
            let length = isWhole ? chars.count : 1
            guard let rect = rect(of: position.node, from: position.offset, to: min(position.offset + length, text.length(of: position.node))) else {
                return CursorSpot(x: 0, lineTop: 0, glyph: nil)
            }
            // 符号格的字形在格子里居中：光标对齐格子，不对齐字形
            let box = symbolFrame(position.node) ?? rect
            let isInk = !chars.isEmpty && chars != [0x20] && length == chars.count
            return CursorSpot(x: box.minX, lineTop: lineTop(of: rect), glyph: isInk ? (position, chars) : nil)
        }
        // 文本之后的空白：行里没有，从文本实际结束的地方接着按空格宽度数
        let last = nodes.upperBound - 1, length = text.length(of: last)
        guard let tail = symbolFrame(last) ?? rect(of: last, from: length, to: length) else { return CursorSpot(x: 0, lineTop: 0, glyph: nil) }
        return CursorSpot(x: tail.maxX + typesetter.builder.spacesWidth(index - text.starts[nodes.upperBound]), lineTop: lineTop(of: tail), glyph: nil)
    }

    /// 所在视觉行的顶：普通行会折行，光标得跟到第二行去
    private func lineTop(of rect: CGRect) -> Double {
        pitch > 0 ? max(0, (rect.minY / pitch + 0.5).rounded(.down)) * pitch : 0
    }

    private func rect(of node: Int, from: Int, to: Int) -> CGRect? { arrangement.rect(of: node, from: from, to: to).map(typesetter.css) }

    private func symbolFrame(_ node: Int) -> CGRect? {
        if content.isAnchored { return nil }
        return arrangement.frame(of: node).map(typesetter.css)
    }

    // MARK: 光标

    /// 在 spot 处画光标（nil = 不画）；会按原版规则夹进行宽，并把压住的字用背景色重画一遍
    public func setCursor(_ style: CursorStyle?, at spot: CursorSpot?) {
        knownInkOverflow = nil
        guard let style, let spot else { return cursor = nil }
        let length = typesetter.length, css: (LayoutUnit) -> Double = typesetter.css
        let width = length(style.shape == .bar ? 2 : style.width), height = style.boxHeight
        let bottom = JSNumber.rounded(spot.lineTop + pitch, 2)
        let lastLeft = max(0, Double(clientWidth) - css(width))
        let box = LayoutRect(x: length(spot.x > lastLeft ? lastLeft : JSNumber.rounded(spot.x, 2)), y: length(bottom - height), width: width, height: length(height))
        let visible = typesetter.css(box).offsetBy(dx: 0, dy: style.translateY)
        cursor = RowCursor(box: box, shift: style.translateY * typesetter.devicePixelRatio, color: style.color,
                           glyph: style.shape == .block ? spot.glyph.flatMap { cursorGlyph($0.position, $0.text, in: visible) } : nil)
    }

    private func cursorGlyph(_ position: RowPosition, _ chars: [UInt16], in box: CGRect) -> RowCursor.Glyph? {
        let row = arrangement
        guard !row.isInvisible(position.node), let rect = rect(of: position.node, from: position.offset, to: position.offset + chars.count) else { return nil }
        // 光标块比窄字（i、l、标点）宽，会连后面那个字的左半边一起盖住：同一段文字里紧跟着、也落在块底下的字一并重画，
        // 超出块的部分反正会被裁掉
        let place = row.place(of: position.node)
        let node = rowText.text[rowText.starts[position.node]..<rowText.starts[position.node + 1]]
        var text = chars
        var next = node.startIndex + position.offset + chars.count
        while next < node.endIndex, text.count < 8 {
            let isPair = node[next] & 0xfc00 == 0xd800 && next + 1 < node.endIndex && node[next + 1] & 0xfc00 == 0xdc00
            let size = isPair ? 2 : 1, offset = next - node.startIndex
            guard let other = self.rect(of: position.node, from: offset, to: offset + size) else { break }
            if other.minX >= box.maxX - 0.5 || abs(other.minY - rect.minY) > 1 { break }
            text += node[next..<next + size]
            next += size
        }
        let length = typesetter.length
        let lineHeight = typesetter.lineHeight(JSNumber.rounded(rect.height, 2))
        let font = place.block.layout.fragments.first { $0.node == place.node }?.font ?? place.block.font
        return RowCursor.Glyph(block: TextBlock(text, font: font, lineHeight: lineHeight),
                               x: length(JSNumber.rounded(rect.minX - box.minX, 2)), y: length(JSNumber.rounded(rect.minY - box.minY, 2)))
    }

    /// 光标的 border box，给对照测试和局部重绘用
    public var cursorRect: CGRect? { cursor.map { typesetter.css($0.box).offsetBy(dx: 0, dy: $0.shift / typesetter.devicePixelRatio) } }
    /// 光标块上重画的字，没有就是空的
    public var cursorText: [UInt16] { cursor?.glyph?.block.text ?? [] }

    // MARK: 预编辑

    /// 在 spot 处画输入法预编辑文字（nil = 不画）
    public func setPreedit(_ text: [UInt16]?, at spot: CursorSpot?) {
        knownInkOverflow = nil
        guard let text, !text.isEmpty, let spot else { return preedit = nil }
        let row = arrangement
        let block = TextBlock(text, font: row.fonts.strut, lineHeight: row.lineHeight)
        preedit = RowPreedit(block: block, frame: LayoutRect(x: typesetter.length(JSNumber.rounded(spot.x, 2)), y: typesetter.length(JSNumber.rounded(spot.lineTop, 2)),
                                                             width: block.layout.contentRight, height: row.lineHeight))
    }

    /// 预编辑文字的 border box
    public var preeditRect: CGRect? { preedit.map { typesetter.css($0.frame) } }
}
