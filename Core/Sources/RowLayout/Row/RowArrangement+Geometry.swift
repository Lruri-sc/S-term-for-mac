import Basics

/// 行里的文字占了哪块地方。坐标相对行的左上角，单位设备像素
extension RowArrangement {
    /// 一个节点里 [from, to) 的矩形，相当于只选中这几个字时的 Range.getBoundingClientRect
    func rect(of node: Int, from: Int, to: Int) -> LayoutRect? {
        let place = place(of: node), block = place.block
        let lower = block.blockOffset(node: place.node, offset: from), upper = block.blockOffset(node: place.node, offset: to)
        return block.layout.boundingRect(node: place.node, from: lower, to: upper, in: block.text)?.moved(x: place.frame.x, y: place.frame.y)
    }

    /// 从 start 到 end 的外接矩形。夹在中间的符号格、锚定段是整个元素都在里面，连它们的框也算上
    func rect(from start: RowPosition, to end: RowPosition, lengthOf length: (Int) -> Int) -> LayoutRect? {
        var bounds: LayoutRect?
        for node in start.node...max(start.node, end.node) {
            let from = node == start.node ? start.offset : 0, to = node == end.node ? end.offset : length(node)
            if let part = rect(of: node, from: from, to: to) { bounds = bounds.map { $0.union(part) } ?? part }
            if node > start.node, node < end.node, let frame = frame(of: node) { bounds = bounds.map { $0.union(frame) } ?? frame }
        }
        return bounds
    }

    /// 符号格、锚定段自己的框；流式文字没有
    func frame(of node: Int) -> LayoutRect? {
        if case .anchored(let nodes) = content.layout { return frame(ofAnchored: nodes[node]) }
        return symbol(node) == nil ? nil : place(of: node).frame
    }

    /// 行里所有东西的右边缘（文字、符号格的框）。底色、外边距不算
    var contentRight: LayoutUnit {
        guard let flow else { return .zero }
        var right = LayoutUnit.zero
        for fragment in flow.layout.fragments {
            right = max(right, fragment.right)
            if let symbol = symbol(fragment.node) { right = max(right, fragment.x + symbol.layout.contentRight) }
        }
        return right
    }
}
