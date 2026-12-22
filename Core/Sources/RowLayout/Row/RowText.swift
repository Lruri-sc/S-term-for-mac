/// 一行里的文字，和它在各个文本节点里的位置互相换算（原版的 rowTextMap）。
/// 流式行和锚定行都是从第 0 列起每格一个字符，所以行文本下标和网格列也能互相换算
struct RowText {
    private(set) var text: [UInt16] = []
    /// 每个节点从哪里开始，最后多一个总长
    private(set) var starts: [Int] = [0]
    private let isAnchored: Bool

    /// 空行垫的 U+00A0 不算内容，但鼠标选得中，选字时要用 includesFiller 算上它
    init(_ content: RowContent, includesFiller: Bool = false) {
        isAnchored = content.isAnchored
        switch content.layout {
        case .empty: if includesFiller { append(RowContent.filler) }
        case .flow(let nodes): for node in nodes { append(node.text) }
        case .anchored(let nodes): for node in nodes { append(node.text) }
        }
    }

    private mutating func append(_ node: [UInt16]) {
        text += node
        starts.append(text.count)
    }

    var nodeCount: Int { starts.count - 1 }

    func length(of node: Int) -> Int { starts[node + 1] - starts[node] }

    /// 整行最后一个位置
    var end: RowPosition { nodeCount == 0 ? .start : RowPosition(node: nodeCount - 1, offset: length(of: nodeCount - 1)) }

    /// 下标压在哪个节点的第几个字符上；正好在两个节点之间时算后一个的开头
    func position(of index: Int) -> RowPosition? {
        guard nodeCount > 0 else { return nil }
        var low = 0, high = nodeCount - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= index { low = middle } else { high = middle - 1 }
        }
        return RowPosition(node: low, offset: max(0, min(length(of: low), index - starts[low])))
    }

    func index(of position: RowPosition) -> Int { position.node < 0 ? 0 : starts[position.node] + position.offset }

    /// 把一段行文本按节点拆开，part 是节点里的下标
    func forEachNode(in range: Range<Int>, _ body: (_ node: Int, _ part: Range<Int>) -> Void) {
        guard !range.isEmpty, let first = position(of: range.lowerBound) else { return }
        for node in first.node..<nodeCount {
            if starts[node] >= range.upperBound { return }
            let lower = max(range.lowerBound, starts[node]) - starts[node], upper = min(range.upperBound, starts[node + 1]) - starts[node]
            if lower < upper { body(node, lower..<upper) }
        }
    }

    // MARK: 段：鼠标选字的单位

    /// node 所在的段从哪个节点到哪个节点。流式行整行是一段；锚定行里每一段各自独立，词和三击都不会跨过去
    func paragraph(of node: Int) -> Range<Int> { isAnchored ? node..<node + 1 : 0..<nodeCount }

    /// 段内下标 → 位置。压在两个节点之间时算前一个的末尾，和浏览器归一化插入点的方向一致
    func position(inParagraph nodes: Range<Int>, offset: Int) -> RowPosition {
        let index = starts[nodes.lowerBound] + offset
        let node = nodes.first { starts[$0 + 1] >= index } ?? nodes.upperBound - 1
        return RowPosition(node: node, offset: index - starts[node])
    }
}
