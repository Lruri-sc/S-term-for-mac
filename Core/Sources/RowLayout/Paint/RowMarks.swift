/// 一行上叠着的选区、查找命中和链接，按文本节点拆开
struct RowMarks {
    private var nodes: [TextMarks]

    /// 这一行什么都没叠就是 nil
    init?(_ overlay: RowOverlay, on row: RowArrangement, text: RowText) {
        nodes = Array(repeating: TextMarks(), count: row.nodeCount)
        for (kind, ranges) in [(TextMarks.Highlight.match, overlay.matches), (.activeMatch, overlay.activeMatches), (.link, overlay.links)] where !ranges.isEmpty {
            var parts: [Int: [Range<Int>]] = [:]
            for range in ranges {
                text.forEachNode(in: range) { node, part in
                    let place = row.place(of: node)
                    let lower = place.block.blockOffset(node: place.node, offset: part.lowerBound), upper = place.block.blockOffset(node: place.node, offset: part.upperBound)
                    if lower < upper { parts[node, default: []].append(lower..<upper) }
                }
            }
            for (node, ranges) in parts { nodes[node].highlight(kind, ranges) }
        }
        if let selection = overlay.selection {
            for node in nodes.indices {
                if let start = selection.start, start.node > node { continue }
                if let end = selection.end, end.node < node { break }
                let place = row.place(of: node)
                func offset(_ position: RowPosition?) -> Int? {
                    position.flatMap { $0.node == node ? place.block.blockOffset(node: place.node, offset: $0.offset) : nil }
                }
                nodes[node].selection = TextMarks.Selection(start: offset(selection.start), end: offset(selection.end))
            }
        }
        if nodes.allSatisfy(\.isEmpty) { return nil }
    }

    subscript(node: Int) -> TextMarks { nodes[node] }
}
