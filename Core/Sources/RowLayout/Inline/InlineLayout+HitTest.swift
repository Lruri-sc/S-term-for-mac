import Basics

/// 从坐标找插入点，规则照 Blink 的 InlineCursor::PositionForPoint…
extension InlineLayout {
    /// 一个插入点：第几截文字，加上整段文字里的下标。行内块里面怎么算由外面决定，这里只说是哪一截
    struct Caret {
        let fragment: Int
        let offset: Int
        /// 软折行处同一个下标有两个位置：true = 上一行的末尾
        let isLineEnd: Bool
    }

    /// 离 (x, y) 最近的插入点。在第一行上面算第一行开头，在最后一行下面算最后一行末尾（mac 的习惯）
    func caret(nearestX x: LayoutUnit, y: LayoutUnit, in text: [UInt16]) -> Caret? {
        let filled = lines.filter { line in line.fragments.contains { !fragments[$0].isHyphen } }
        guard let first = filled.first, let last = filled.last else { return nil }
        if y < first.top { return edge(of: first, atEnd: false) }
        guard let line = filled.first(where: { y < $0.bottom }) else { return edge(of: last, atEnd: true) }
        return caret(nearestX: x, inLine: line, text)
    }

    private func edge(of line: Line, atEnd: Bool) -> Caret? {
        let own = line.fragments.filter { !fragments[$0].isHyphen }
        guard let index = atEnd ? own.last : own.first else { return nil }
        return Caret(fragment: index, offset: atEnd ? fragments[index].end : fragments[index].start, isLineEnd: atEnd)
    }

    private func caret(nearestX x: LayoutUnit, inLine line: Line, _ text: [UInt16]) -> Caret? {
        var after: Int?
        var before: Int?
        for index in line.fragments where !fragments[index].isHyphen {
            let fragment = fragments[index]
            if x < fragment.x {
                if after.map({ fragment.x < fragments[$0].x }) ?? true { after = index }
            } else if x >= fragment.right {
                if before.map({ fragment.right > fragments[$0].right }) ?? true { before = index }
            } else {
                return caret(nearestX: x, inFragment: index, text)
            }
        }
        // 两头都够得着时偏向右边那一截
        return (after ?? before).flatMap { caret(nearestX: x, inFragment: $0, text) }
    }

    func caret(nearestX x: LayoutUnit, inFragment index: Int, _ text: [UInt16]) -> Caret {
        let fragment = fragments[index]
        guard let shape = fragment.shape else { return Caret(fragment: index, offset: x < fragment.right ? fragment.start : fragment.end, isLineEnd: false) }
        let offset = shape.caretOffset(nearest: Float((x - fragment.x).double), in: text)
        return Caret(fragment: index, offset: offset, isLineEnd: offset == fragment.end && lines[fragment.line].lastFragment == index)
    }
}
