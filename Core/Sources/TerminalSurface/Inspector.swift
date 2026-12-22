import CoreGraphics
import RowLayout

/// 单元测试用的口子：读内部状态，直接改滚动位置和选区。只有写了 `@_spi(Inspection) import` 的才看得见，app 里不用
@_spi(Inspection) public struct Inspector {
    private let surface: TerminalSurface
    private var container: ScrollContainer { surface.container }
    private var rows: RowList { surface.rows }

    fileprivate init(_ surface: TerminalSurface) { self.surface = surface }

    // MARK: 状态

    public var metrics: GridMetrics { surface.typesetter.metrics }
    public var scrollTop: Double { container.cssScrollTop }
    public var scrollHeight: Int { container.cssScrollHeight }
    public var clientSize: (width: Int, height: Int) { (container.cssClientWidth, container.cssClientHeight) }
    public var isPaddingExtended: Bool { surface.paddingExtension != nil }
    public var inputAnchor: CGPoint { surface.inputAnchor }
    public var isLinkHovered: Bool { surface.hoveredLink != nil }

    /// 终端里选中的文字。查找框里选中的不算
    public var selectedText: [UInt16] { surface.selection.copyText }

    /// 没有事要做了：没有排着队的渲染，没有欠着内容的行，滚动也停了
    public var isSettled: Bool { surface.queue.isEmpty && rows.staleCount == 0 && !container.owesScrollEvent && surface.nextViewport == nil && surface.smoothScroll == nil }

    // MARK: 行

    public struct RowState {
        /// 在内容区里的位置，CSS px
        public let frame: CGRect
        public let box: RowBox
    }

    /// 视口上下各多出 `margin` 的范围里的行
    public func rows(margin: Double) -> [RowState] {
        let view = container.viewport.container.insetBy(dx: 0, dy: -margin)
        return rows.rows.indices.compactMap { index in
            let row = rows.rows[index]
            let frame = CGRect(origin: container.origin(ofRow: index), size: CGSize(width: Double(container.cssClientWidth), height: row.box.height))
            return frame.maxY < view.minY || frame.minY > view.maxY ? nil : RowState(frame: frame, box: row.box)
        }
    }

    /// 光标或预编辑文字所在的那一行
    public var cursorRow: RowState? {
        guard let row = surface.cursorRow, let index = rows.index(of: row.id) else { return nil }
        return RowState(frame: CGRect(origin: container.origin(ofRow: index), size: CGSize(width: Double(container.cssClientWidth), height: row.box.height)), box: row.box)
    }

    // MARK: 查找

    public struct FindState {
        public let isOpen: Bool
        public let counter: [UInt16]
        public let value: [UInt16]
        public let selection: Range<Int>
        public let scroll: Int
    }

    public var find: FindState {
        let find = surface.find
        return FindState(isOpen: find.isOpen, counter: find.counter, value: find.field.text, selection: find.field.selection.range, scroll: find.scroll)
    }

    // MARK: 直接改

    /// scrollTop = y
    public func scroll(to y: Double) {
        container.scroll(toCSS: y)
        surface.requestFrame()
    }

    /// 原版的 scrollToBottom()
    public func scrollToBottom() { surface.scrollToBottom() }

    /// 选中一段：两端各是第几行、行文本里第几个字之前。正好在两个节点中间时算后一个的开头
    public func select(from: (row: Int, offset: Int), to: (row: Int, offset: Int)) {
        func place(_ end: (row: Int, offset: Int)) -> Place {
            let nodes = RowText(rows.rows[end.row].box.content).nodes
            var start = nodes.reduce(0) { $0 + $1.count }
            for (node, text) in nodes.enumerated().reversed() {
                start -= text.count
                if end.offset >= start { return Place(row: end.row, RowPosition(node: node, offset: min(text.count, end.offset - start))) }
            }
            return Place(row: end.row, .start)
        }
        guard rows.rows.indices.contains(from.row), rows.rows.indices.contains(to.row) else { return }
        surface.selection.set(SelectionRange(base: place(from), extent: place(to)), by: .character)
        surface.requestFrame()
    }
}

extension TerminalSurface {
    @_spi(Inspection) public var inspector: Inspector { Inspector(self) }
}
