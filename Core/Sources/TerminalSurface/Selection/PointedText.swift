import CoreGraphics
import RowLayout

/// 鼠标指着的地方对应哪个插入位置
struct PointedText {
    let rows: RowList
    let viewport: Viewport
    /// 滚到了哪里，设备像素
    let scrollOffset: Int

    private var container: CGRect { viewport.container }

    /// 行 border box 左上角在内容区里的位置，CSS px
    func origin(ofRow index: Int) -> CGPoint {
        CGPoint(x: container.minX, y: container.minY + (rows.top(of: index) - Double(scrollOffset)) / viewport.scale)
    }

    /// 压着哪一行；落在行与行之间的缝里、或者容器外面是 nil
    func row(atX x: Double, y: Double) -> Int? {
        guard container.contains(CGPoint(x: x, y: y)) else { return nil }
        let position = (y - container.minY) * viewport.scale + Double(scrollOffset)
        let index = rows.firstRow(endingAfter: position)
        return index < rows.placedCount && rows.top(of: index) <= position ? index : nil
    }

    /// 选字用：不管指着哪里，都归到最近的一行。缝里归近的那一行的末尾或开头，和横坐标无关
    func nearest(toX x: Double, y: Double) -> TextPoint<Place> {
        guard rows.placedCount > 0 else { return TextPoint(position: Place(row: 0, .start)) }
        // 命中测试把指针当成一个设备像素大小的方块
        let position = (y * viewport.scale).rounded(.down) - container.minY * viewport.scale + Double(scrollOffset)
        let index = rows.firstRow(endingAfter: position)
        guard index < rows.placedCount else { return end(ofRow: rows.placedCount - 1) }
        let top = rows.top(of: index)
        if position < top {
            guard index > 0 else { return start(ofRow: 0) }
            let above = rows.bottom(of: index - 1)
            return position - above <= top - 1 - position ? end(ofRow: index - 1) : start(ofRow: index)
        }
        let point = rows.rows[index].box.insertionPoint(atX: x - container.minX, y: (position - top) / viewport.scale)
        return TextPoint(position: Place(row: index, point.position), isLineEnd: point.isLineEnd)
    }

    private func start(ofRow index: Int) -> TextPoint<Place> { TextPoint(position: Place(row: index, RowPosition(node: 0, offset: 0))) }
    private func end(ofRow index: Int) -> TextPoint<Place> { TextPoint(position: Place(row: index, rows.rows[index].box.endPosition)) }
}
