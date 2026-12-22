import RowLayout

/// 一行在选区眼里的样子：由一段或几段文字组成。流式行整行是一段；锚定行里每个文本节点自成一段；
/// 空行是一个垫高度用的 U+00A0。双击、三击、跨段的换行都按"段"算。
struct RowText {
    /// 每个文本节点的文字，至少有一个
    let nodes: [[UInt16]]
    private let isAnchored: Bool

    init(_ content: RowContent) {
        switch content.layout {
        case .empty: (nodes, isAnchored) = ([[0xA0]], false)
        case .flow(let list): (nodes, isAnchored) = (list.map(\.text), false)
        case .anchored(let list): (nodes, isAnchored) = (list.isEmpty ? [[]] : list.map(\.text), true)     // 带底色的一行里只有零宽字符时，一段都没有
        }
    }

    /// 段的编号从 0 数
    var paragraphCount: Int { isAnchored ? nodes.count : 1 }

    func paragraph(of position: RowPosition) -> Int { isAnchored ? max(0, min(position.node, nodes.count - 1)) : 0 }

    func text(ofParagraph index: Int) -> [UInt16] { isAnchored ? nodes[index] : Array(nodes.joined()) }

    /// 位置在它那一段里是第几个字之前
    func offset(of position: RowPosition) -> Int {
        guard isAnchored else { return index(of: position) }
        return position.node < nodes.count ? max(0, position.offset) : nodes.last?.count ?? 0
    }

    /// 位置在整行文字里是第几个字之前
    func index(of position: RowPosition) -> Int {
        position.node < 0 ? 0 : nodes[..<position.node].reduce(0) { $0 + $1.count } + max(0, position.offset)
    }

    /// 段首、第一个字之前。三击选中一段时停在下一段的这里：和停在它的第一个字上只差一点，前一段的行尾不多垫一格
    func lead(ofParagraph index: Int) -> RowPosition { index == 0 ? .start : RowPosition(node: index, offset: -1) }

    /// 选区画到哪为止。停在一段的段首、停在光标上，都等于停在前一段的末尾
    func paintedEnd(_ position: RowPosition) -> RowPosition {
        position.offset < 0 || position.node == nodes.count ? RowPosition(node: position.node - 1, offset: nodes[position.node - 1].count) : position
    }

    /// 光标（或组字中的文字）是行里最后一个元素，在选区眼里自成一段，里面没有字
    var cursor: RowPosition { RowPosition(node: nodes.count, offset: 0) }

    /// 两个节点交界的地方归前一个节点，和浏览器规整选区端点的规则一致
    func position(paragraph: Int, offset: Int) -> RowPosition {
        if isAnchored { return RowPosition(node: paragraph, offset: offset) }
        var rest = offset
        for (index, node) in nodes.enumerated() {
            if rest <= node.count, rest > 0 || index == 0 { return RowPosition(node: index, offset: rest) }
            rest -= node.count
        }
        return end
    }

    var end: RowPosition { RowPosition(node: nodes.count - 1, offset: nodes.last?.count ?? 0) }
}
