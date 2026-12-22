import CoreGraphics

/// 终端容器：一摞行加一个滚动位置，相当于原版的 #terminal-container，以及浏览器替它做的那些事。
/// 名字里没标 CSS 的长度都是设备像素。
final class ScrollContainer {
    let rows: RowList
    private(set) var viewport: Viewport
    private var scroll = ScrollState()
    private var anchor: ScrollAnchor?
    private var isResized = true
    /// 画着光标或预编辑文字的那一行
    private(set) var cursorRow: Row?

    init(rows: RowList, viewport: Viewport) {
        self.rows = rows
        self.viewport = viewport
        rows.setWidth(viewport.container.width)
    }

    /// 窗口尺寸或缩放比变了
    func resize(to viewport: Viewport) {
        guard viewport != self.viewport else { return }
        if viewport.scale != self.viewport.scale {
            scroll.rescale(by: viewport.scale / self.viewport.scale)
            rows.invalidateGeometry()
            anchor = nil
        }
        self.viewport = viewport
        rows.setWidth(viewport.container.width)
        isResized = true
    }

    // MARK: 排版

    /// 读任何位置之前都要先调用；什么都没变时不花时间
    func layoutIfNeeded() {
        guard rows.needsLayout || isResized else { return }
        isResized = false
        chooseAnchor()
        let isDisqualified = anchor?.hasMarginChanged(in: rows) ?? false
        rows.layout()
        // 所有行都换过一遍的话这时才有得挑。滚动位置还没按新高度夹过：锚点记着原来滚到哪里，
        // 以后窗口再变矮就能回到那里
        if anchor == nil { chooseAnchor() }
        updateMaximum()
        guard let displacement = anchor?.displacement(in: rows, scale: viewport.scale, offset: scroll.offset), displacement != 0 else { return }
        if isDisqualified { anchor = nil } else { scroll.compensate(by: displacement) }
    }

    private func chooseAnchor() {
        if scroll.offset == 0 { return anchor = nil }
        if let anchor, anchor.isAlive(in: rows) { return }
        anchor = ScrollAnchor(rows: rows, scale: viewport.scale, offset: scroll.offset, viewHeight: viewHeight)
    }

    var viewHeight: Int { viewport.containerPixels.height }
    private var contentHeight = 0

    /// 光标或预编辑文字画好、挪走之后
    func cursorChanged(in row: Row?) {
        cursorRow = row
        if !rows.needsLayout { updateMaximum() }
    }

    /// 光标可以比行高，回退字体的字也可能比行高：它们伸到最后一行下面时，能滚到的内容算到它们的底边为止
    private func updateMaximum() {
        var bottom = rows.contentHeight
        if let last = rows.rows.last { bottom = max(bottom, rows.overflowBottom(of: last)) }
        if let cursorRow, rows.index(of: cursorRow.id) != nil { bottom = max(bottom, rows.overflowBottom(of: cursorRow)) }
        contentHeight = Int(bottom.rounded())
        scroll.setMaximum(contentHeight - viewHeight)
    }

    // MARK: 滚动

    /// 滚到了哪里
    var offset: Int { scroll.offset }
    var maximumOffset: Int { scroll.maximum }
    var isAtBottom: Bool { scroll.offset == scroll.maximum }

    func scroll(to target: Double) {
        layoutIfNeeded()
        if scroll.scroll(to: target) { anchor = nil }
    }

    /// 等于给 scrollTop 赋值：对齐到整个设备像素
    func scroll(toCSS top: Double) { scroll(to: (top * viewport.scale + 0.5).rounded(.down)) }

    func scroll(by delta: Double) {
        layoutIfNeeded()
        if scroll.scroll(by: delta) { anchor = nil }
    }

    /// 让内容里高 1 像素的一条露出来，挪得越少越好
    func scroll(revealing y: Int) {
        if y < offset { scroll(to: Double(y)) } else if y + 1 > offset + viewHeight { scroll(to: Double(y + 1 - viewHeight)) }
    }

    func scrollToBottom() {
        layoutIfNeeded()
        scroll(to: Double(scroll.maximum))
    }

    /// 离底部不到这么多 CSS px 就当作贴着底
    private static let nearBottomThreshold = 32.0
    var isNearBottom: Bool {
        layoutIfNeeded()
        return Double(cssScrollHeight) - cssScrollTop - Double(cssClientHeight) <= Self.nearBottomThreshold
    }

    var owesScrollEvent: Bool { scroll.owesEvent }
    func takeScrollEvent() -> Bool { scroll.takeEvent() }
    func commitFrame() { scroll.commit() }

    /// 把欠着的行补上几行。本来贴着底的还贴着底，画面上看不出来
    func catchUp(_ work: () -> Void) {
        layoutIfNeeded()
        let wasAtBottom = isAtBottom
        work()
        layoutIfNeeded()
        if wasAtBottom { scroll.followBottom() }
    }

    // MARK: 网页里读到的那几个数，CSS px

    var cssScrollTop: Double { Double(scroll.offset) / viewport.scale }
    var cssScrollHeight: Int { cssInteger(max(contentHeight, viewHeight)) }
    var cssClientHeight: Int { cssInteger(viewHeight) }
    var cssClientWidth: Int { cssInteger(viewport.containerPixels.width) }

    /// 浏览器给网页看的这几个尺寸都是整数，除不尽时进一
    private func cssInteger(_ pixels: Int) -> Int { Int((Double(pixels) + (viewport.scale > 1 ? 1 : 0)) / viewport.scale) }

    // MARK: 位置

    /// 某一行 border box 左上角在内容区里的位置，CSS px
    func origin(ofRow index: Int) -> CGPoint { pointing.origin(ofRow: index) }

    /// 鼠标指着什么
    var pointing: PointedText { PointedText(rows: rows, viewport: viewport, scrollOffset: scroll.offset) }

    /// 某一行上边缘在画布上的位置
    func canvasTop(ofRow index: Int) -> Int { viewport.containerPixels.y + Int((rows.top(of: index) - Double(scroll.offset)).rounded()) }

    /// 视口里看得见的行（不含只有墨迹伸进来的）
    var visibleRows: Range<Int> {
        let first = rows.firstRow(endingAfter: Double(scroll.offset))
        var last = first
        while last < rows.placedCount, rows.top(of: last) < Double(scroll.offset + viewHeight) { last += 1 }
        return first..<last
    }
}
