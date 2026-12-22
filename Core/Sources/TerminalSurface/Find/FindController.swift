import CoreGraphics
import InputLogic
import RowLayout

/// 查找（Cmd+F）：查找条开没开、框里的字、命中了哪些、停在哪一处。
/// 从最新的一处开始，"下一个"往更早的方向找 —— 终端里要找的东西通常在上面。
final class FindController {
    private let container: ScrollContainer
    private let typesetter: RowTypesetter

    private(set) var isOpen = false
    private(set) var session = FindSession()
    /// 查找条关掉之后，框里的字和计数都还留着，下次打开接着用
    private(set) var field = TextFieldModel()
    private(set) var counter: [UInt16] = []
    /// 输入框横着滚了多少，设备像素
    private(set) var scroll = 0
    /// 拖着文字悬在输入框上：放下会插在哪
    var dropOffset: Int?
    /// 行变过，命中的位置可能都不对了，画完要重搜
    private var needsRefresh = false
    private var cachedLayout: FindBarLayout?

    /// 框里的字、选区或插入点变过一次就加一：插入点要从亮开始重新闪
    private(set) var edits = 0

    init(container: ScrollContainer, typesetter: RowTypesetter) {
        self.container = container
        self.typesetter = typesetter
    }

    // MARK: 开和关

    /// 选中了一段（不跨行）就直接找它。打开之后由调用方开始搜
    func open(selectedText: [UInt16]) {
        if !selectedText.isEmpty, !selectedText.contains(0x0A) { field.setText(selectedText) }
        isOpen = true
        field.selectAll()
        textChanged()
    }

    func close() {
        isOpen = false
        dropOffset = nil
        session.close()
        invalidateLayout()
    }

    // MARK: 搜

    func rowsChanged() { needsRefresh = true }

    /// 从最新的一处开始找
    func search() {
        needsRefresh = false
        session.search(field.text, in: container.rows)
        updateCounter()
        revealActiveMatch()
    }

    /// 画完一帧之后：命中的位置重新算一遍，停在原来那一处，也不去动滚动位置
    func refreshAfterRender() {
        guard isOpen, needsRefresh else { return }
        needsRefresh = false
        session.refresh(field.text, in: container.rows)
        updateCounter()
    }

    func step(_ direction: FindSession.Direction) {
        guard isOpen, session.step(direction) else { return }
        updateCounter()
        revealActiveMatch()
    }

    private func updateCounter() {
        let text = Array(session.counterText.utf16)
        guard text != counter else { return }
        // 换掉计数里的文字时，浏览器顺带把正在打的这一步撤销记录收了尾
        if !counter.isEmpty, !isComposing { field.history.closeStep() }
        counter = text
        invalidateLayout()
    }

    /// 把当前这一处滚到看得见的地方，看不见时放到中间
    private func revealActiveMatch() {
        guard let match = session.activeMatch, let first = match.spans.first, let last = match.spans.last else { return }
        container.layoutIfNeeded()
        let view = container.viewport.container
        guard let top = rect(of: first)?.minY, let bottom = rect(of: last)?.maxY, top < view.minY || bottom > view.maxY else { return }
        container.scroll(toCSS: container.cssScrollTop + Double(top - view.minY - max(0, (view.height - (bottom - top)) / 2)))
    }

    private func rect(of span: RowSpan) -> CGRect? {
        let origin = container.origin(ofRow: span.row)
        return container.rows.rows[span.row].box.boundingRect(span.range)?.offsetBy(dx: origin.x, dy: origin.y)
    }

    // MARK: 输入框

    /// 改输入框里的东西都走这里：字变了要重搜，插入点挪了要滚到看得见的地方。
    /// `reveals`：鼠标点选、全选、撤销、粘贴不滚动
    func edit<Result>(reveals: Bool = true, _ change: (inout TextFieldModel) -> Result) -> Result {
        let (revision, selection) = (field.revision, field.selection)
        let result = change(&field)
        if field.revision != revision {
            textChanged()
            if reveals { revealCaret(centersHidden: false) }
            if isOpen { search() }
        } else if field.selection != selection {
            edits += 1
            if reveals { revealCaret(centersHidden: true) }
        }
        return result
    }

    /// 撤销记录整个页面共用一份，终端里打的字也占一步
    func noteTerminalTyping() { field.history.noteTerminalTyping() }

    private func textChanged() {
        edits += 1
        invalidateLayout()
        if !isOpen { scroll = 0 }
    }

    private func revealCaret(centersHidden: Bool) {
        if isOpen { scroll = layout.scroll(revealing: field.selection.extent, from: scroll, centersHidden: centersHidden) }
    }

    /// 让文字里宽 1 像素的一条露出来，挪得越少越好
    func scrollField(revealing x: Double) {
        let width = layout.input.width
        if x < Double(scroll) { scrollField(to: Int(x.rounded())) } else if x + 1 > Double(scroll) + width { scrollField(to: Int((x + 1 - width).rounded())) }
    }

    func scrollField(to target: Int) { scroll = max(0, min(layout.maximumScroll, target)) }

    /// 焦点离开时退回开头
    func fieldLostFocus() { scroll = 0 }
    func fieldGotFocus() { edits += 1 }

    var isComposing: Bool { field.markedRange != nil }
    func finishComposition() { field.finishComposition() }

    // MARK: 布局

    var layout: FindBarLayout {
        if let cachedLayout { return cachedLayout }
        let made = FindBarLayout(text: field.text, counter: counter, typesetter: typesetter, viewport: container.viewport)
        cachedLayout = made
        scroll = min(scroll, made.maximumScroll)   // 字少了、字号小了：滚过头的收回来
        return made
    }

    /// 字、字体、字号、窗口尺寸变了
    func invalidateLayout() { cachedLayout = nil }

    /// 指针在查找条的什么地方
    enum Part { case input, counter, padding }

    func part(atX x: Double, y: Double) -> Part? {
        guard isOpen else { return nil }
        let layout = layout, point = CGPoint(x: x * layout.scale, y: y * layout.scale)
        if layout.input.contains(point) { return .input }
        if layout.counter.contains(point) { return .counter }
        return layout.bar.contains(point) ? .padding : nil
    }

    /// 离指针最近的插入位置。指针可以在框外面：上面算开头，下面算末尾
    func fieldOffset(atX x: Double, y: Double) -> Int {
        let layout = layout
        if y * layout.scale < layout.input.minY { return 0 }
        if y * layout.scale >= layout.input.maxY { return field.text.count }
        return layout.offset(atX: x * layout.scale - layout.input.minX + Double(scroll))
    }

    func counterOffset(atX x: Double) -> Int {
        let layout = layout
        return layout.counterText.offset(atX: x - layout.counter.minX / layout.scale)
    }

    var selectedText: [UInt16] { Array(field.text[field.selection.range]) }

    /// 插入点在内容区里的位置，CSS px
    var caretRect: CGRect {
        let layout = layout, caret = layout.caret(at: field.markedRange?.lowerBound ?? field.selection.extent)
        return layout.css(CGRect(x: layout.input.minX + caret.left - Double(scroll), y: Double(layout.caretTop), width: caret.width, height: Double(layout.caretHeight)))
    }
}
