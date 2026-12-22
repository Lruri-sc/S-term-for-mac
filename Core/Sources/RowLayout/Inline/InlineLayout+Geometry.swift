import Basics

/// 行内内容里一段文字占了哪块地方
extension InlineLayout {
    /// fragment 里 [from, to) 这些字的矩形。整截都要时直接用排版宽度，否则按插入点向外取整到 1/64
    func rect(of fragment: Fragment, from: Int, to: Int, in text: [UInt16]) -> LayoutRect {
        guard let shape = fragment.shape, from != fragment.start || to != fragment.end else { return fragment.rect }
        let start = shape.caretPosition(from, in: text, midCluster: .start), end = shape.caretPosition(to, in: text, midCluster: .end)
        return start == end ? fragment.column(from: .floor(Double(start)), to: .floor(Double(start))) : fragment.column(between: start, end)
    }

    /// 高亮把一截文字切成几小段之后，每一小段画字、画线的范围。
    /// 和 rect 不同，切点落在一个字素中间时两头都算到字素后面：整个字素归前一段画
    func partRect(of fragment: Fragment, _ range: Range<Int>, in text: [UInt16]) -> LayoutRect {
        guard let shape = fragment.shape, !fragment.isHyphen else { return fragment.rect }
        return fragment.column(between: shape.caretPosition(range.lowerBound, in: text, midCluster: .end), shape.caretPosition(range.upperBound, in: text, midCluster: .end))
    }

    /// 节点里 [from, to) 的外接矩形，等于 Range.getBoundingClientRect。from、to 是整段文字里的下标
    func boundingRect(node: Int, from: Int, to: Int, in text: [UInt16]) -> LayoutRect? {
        var bounds: LayoutRect?
        var first: LayoutRect?
        var firstCollapsed: LayoutRect?
        var includesHyphen = false
        for fragment in fragments where fragment.node == node {
            if fragment.isHyphen {
                guard includesHyphen else { continue }
                let whole = rect(of: fragment, from: fragment.start, to: fragment.end, in: text)
                first = first ?? whole
                if !whole.isEmpty { bounds = bounds?.union(whole) ?? whole }
                continue
            }
            if from > fragment.end || to < fragment.start { includesHyphen = false; continue }
            includesHyphen = fragment.end <= to
            let lower = max(from, fragment.start), upper = min(to, fragment.end)
            let piece = rect(of: fragment, from: lower, to: upper, in: text)
            // 只碰到边上的那些截是空的，有真东西时不算它们
            if lower >= upper { firstCollapsed = firstCollapsed ?? piece; continue }
            first = first ?? piece
            if !piece.isEmpty { bounds = bounds?.union(piece) ?? piece }
        }
        return bounds ?? first ?? firstCollapsed
    }
}

private extension InlineLayout.Fragment {
    /// 两个插入点之间，向外取整到 1/64
    func column(between a: Float, _ b: Float) -> LayoutRect { column(from: .floor(Double(min(a, b))), to: .ceil(Double(max(a, b)))) }

    func column(from left: LayoutUnit, to right: LayoutUnit) -> LayoutRect { LayoutRect(x: x + left, y: top, width: right - left, height: height) }
}
