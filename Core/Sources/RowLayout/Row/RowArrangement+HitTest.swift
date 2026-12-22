import Basics

/// 指针落在哪个字上，规则照 Blink 的命中测试
extension RowArrangement {
    struct Caret {
        let position: RowPosition
        /// 软折行处同一个位置既是上一行的末尾也是下一行的开头：true = 点在上一行末尾
        let isLineEnd: Bool
    }

    /// 点中的插入位置（document.caretPositionFromPoint 和鼠标选字都用它）。
    /// 锚定行里没有段盖着的地方返回 nil：那里点中的是撑高度的占位符
    func caret(atX x: LayoutUnit, y: LayoutUnit) -> Caret? {
        // 命中测试把指针当成一个像素大小的方块
        let pointer = LayoutRect(x: x, y: y, width: LayoutUnit(1), height: LayoutUnit(1))
        guard let flow else {
            guard let node = (0..<nodeCount).last(where: { frame(of: $0)?.intersects(pointer) == true }) else { return nil }
            return caret(inPiece: node, x, y)
        }
        let layout = flow.layout
        if let hit = hitFragment(pointer) {
            let node = layout.fragments[hit].node
            if symbol(node) != nil { return caret(inPiece: node, x, y) }
            // 文字框取整之后可能比真正的范围大一点：点中的那个节点里，哪一截真的盖着指针就算哪一截
            if let own = layout.fragments.indices.first(where: { layout.fragments[$0].node == node && !layout.fragments[$0].isHyphen && layout.fragments[$0].rect.enclosingContains(x, y) }) {
                return caret(layout.caret(nearestX: x, inFragment: own, flow.text), in: flow)
            }
        }
        guard let nearest = layout.caret(nearestX: x, y: y, in: flow.text) else { return nil }
        let node = layout.fragments[nearest.fragment].node
        return symbol(node) == nil ? caret(nearest, in: flow) : caret(inPiece: node, x, y)
    }

    /// 指针压着第几截。后画的先问，带透明度的内容画在最后
    private func hitFragment(_ pointer: LayoutRect) -> Int? {
        guard let flow, case .flow(let nodes) = content.layout else { return nil }
        let fragments = flow.layout.fragments
        func isHit(_ index: Int) -> Bool {
            let fragment = fragments[index]
            guard let symbol = symbol(fragment.node) else { return fragment.rect.intersectsSnapped(pointer) }
            let inner = symbol.layout.fragments.first?.rect.moved(x: fragment.x, y: fragment.top)
            return fragment.rect.intersects(pointer) || inner?.intersectsSnapped(pointer) == true
        }
        return fragments.indices.last { nodes[fragments[$0].node].style.isDim && isHit($0) } ?? fragments.indices.last { !nodes[fragments[$0].node].style.isDim && isHit($0) }
    }

    private func caret(_ caret: InlineLayout.Caret, in flow: TextBlock) -> Caret {
        let node = flow.layout.fragments[caret.fragment].node
        return Caret(position: RowPosition(node: node, offset: flow.nodeOffset(node: node, blockOffset: caret.offset)), isLineEnd: caret.isLineEnd)
    }

    /// 符号格和锚定段里面只有一行字
    private func caret(inPiece node: Int, _ x: LayoutUnit, _ y: LayoutUnit) -> Caret {
        let place = place(of: node), layout = place.block.layout
        let inner = (x: x - place.frame.x, y: y - place.frame.y)
        let length = place.block.text.count
        if !place.extendsSelection {
            // 点在行内块外面时，不管里面的字怎么排，左上方算开头、右下方算末尾
            if inner.x < .zero || inner.y < .zero { return Caret(position: RowPosition(node: node, offset: 0), isLineEnd: false) }
            if inner.x >= place.frame.width || inner.y >= place.frame.height { return Caret(position: RowPosition(node: node, offset: length), isLineEnd: false) }
        }
        let offset = layout.caret(nearestX: inner.x, y: inner.y, in: place.block.text)?.offset ?? 0
        return Caret(position: RowPosition(node: node, offset: offset), isLineEnd: false)
    }
}

private extension LayoutRect {
    func intersects(_ other: LayoutRect) -> Bool {
        !isEmpty && x < other.right && other.x < right && y < other.bottom && other.y < bottom
    }

    func intersectsSnapped(_ other: LayoutRect) -> Bool {
        let area = snapped
        return LayoutRect(x: LayoutUnit(area.x), y: LayoutUnit(area.y), width: LayoutUnit(area.width), height: LayoutUnit(area.height)).intersects(other)
    }

    /// 向外取整之后的框里有没有这个点（点向下取整）
    func enclosingContains(_ px: LayoutUnit, _ py: LayoutUnit) -> Bool {
        (x.floorInt..<max(x.floorInt, right.ceilInt)).contains(px.floorInt) && (y.floorInt..<max(y.floorInt, bottom.ceilInt)).contains(py.floorInt)
    }
}
