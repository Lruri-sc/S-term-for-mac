import CoreGraphics
import InputLogic
import RowLayout

/// 选区和键盘焦点。鼠标怎么选字照 Blink 的 selection_controller.cc：先按下，再拖，最后松开；
/// 坐标都是 CSS px，原点在内容区左上角。
final class SelectionController {
    let container: ScrollContainer
    let find: FindController

    private(set) var focus = KeyboardFocus.terminal
    private(set) var selection = PageSelection.terminalInput
    /// 现在的选区是按字、按词还是按段选出来的。接着拖、接着 Shift+点击，都按它扩
    private(set) var granularity = Granularity.character
    /// 上一次用鼠标在查找框里选字之后，`find.edits` 是多少
    private var fieldEdits = 0

    /// 键盘要离开现在的输入框了。组到一半的字得趁它还在这里时了结
    var willMoveFocus: () -> Void = {}

    var press: MousePress?
    var autoscroll: Autoscroll?
    /// 上一次鼠标按在终端里。⌘↑ / ⌘↓ 滚的是最后点过的地方
    var wasTerminalPressedLast = false

    init(container: ScrollContainer, find: FindController) {
        self.container = container
        self.find = find
    }

    // MARK: 焦点

    /// 键盘交还给终端
    func focusTerminal() {
        guard focus != .terminal else { return }               // 已经在那里的话什么都不发生，选区也留着
        moveFocus(to: .terminal)
        select(.terminalInput)
    }

    func focusFindField() {
        moveFocusToFindField()
        if selection != .findField { select(.findField) }
    }

    /// 只挪焦点，选区留在原地
    func moveFocusToFindField() { moveFocus(to: .findField) }
    func focusPage() { moveFocus(to: .page) }

    private func moveFocus(to new: KeyboardFocus) {
        guard new != focus else { return }
        willMoveFocus()
        if focus == .findField { find.fieldLostFocus() }
        focus = new
        if new == .findField { find.fieldGotFocus() }
    }

    /// 键盘输入永远归终端。选中了文字、或者点到窗口边距上之后，插入点不在输入框里：拿回来，顺带取消选区
    func reclaimKeyboard() {
        if focus == .terminal, isCollapsed { return }
        moveFocus(to: .terminal)
        select(.terminalInput)
    }

    private func select(_ new: PageSelection, by granularity: Granularity = .character) {
        selection = new
        self.granularity = granularity
    }

    /// 和网页一样：插入点在输入框里也算"什么都没选"
    var isCollapsed: Bool { range == nil }

    /// 查找框里选中的东西、插入点要不要画出来
    var isInFindField: Bool { focus == .findField && selection == .findField }

    // MARK: 选中了什么

    var document: DocumentText { DocumentText(rows: container.rows, counter: find.isOpen ? find.counter : [], cursorRowID: container.cursorRow?.id) }

    /// 终端里选中的一段，两端已经排好先后；没选中东西是 nil
    var range: (start: Place, end: Place)? {
        guard case .document(let range) = selection else { return nil }
        let text = document, base = text.place(of: range.base), extent = text.place(of: range.extent)
        return text.canonical(base) == text.canonical(extent) ? nil : base < extent ? (base, extent) : (extent, base)
    }

    /// 要复制的文字
    var copyText: [UInt16] { range.map { document.copyText(from: $0.start, to: $0.end) } ?? [] }

    /// 原样取出来的文字：点一下鼠标之后要不要把焦点还给终端看它是不是空的，往外拖的也是它
    var plainText: [UInt16] { range.map { document.plainText(from: $0.start, to: $0.end) } ?? [] }

    func selectAll() { select(.document(DocumentRange(base: .start, extent: .end))) }
    func clear() { select(.none) }

    // MARK: 改选区

    /// 终端里选中的两端，按此刻的行下标算
    func places(of range: DocumentRange) -> SelectionRange<Place> {
        let text = document
        return SelectionRange(base: text.place(of: range.base), extent: text.place(of: range.extent), isLineEnd: range.isLineEnd)
    }

    /// 返回选区真的变了没有：换一种写法指着同样的两处不算变
    @discardableResult func set(_ new: SelectionRange<Place>, by granularity: Granularity) -> Bool {
        let text = document
        if case .document(let range) = selection, !range.isDirectional {
            let old = places(of: range)
            if old.isLineEnd == new.isLineEnd, text.canonical(old.base) == text.canonical(new.base), text.canonical(old.extent) == text.canonical(new.extent) { return false }
        }
        select(.document(DocumentRange(base: text.position(of: new.base), extent: text.position(of: new.extent), isLineEnd: new.isLineEnd)), by: granularity)
        return true
    }

    var fieldRange: SelectionRange<Int> { SelectionRange(base: find.field.selection.base, extent: find.field.selection.extent) }

    @discardableResult func setField(_ new: SelectionRange<Int>, by granularity: Granularity) -> Bool {
        guard selection != .findField || new.base != fieldRange.base || new.extent != fieldRange.extent else { return false }
        find.edit(reveals: false) { $0.select(.init(base: new.base, extent: new.extent)) }
        select(.findField, by: granularity)
        fieldEdits = find.edits
        return true
    }

    /// 用键盘动过查找框里的选区之后，又从按字开始
    var fieldGranularity: Granularity { fieldEdits == find.edits ? granularity : .character }

    // MARK: 画出来的样子

    /// 某一行里选中的部分
    func overlay(ofRow index: Int, _ range: (start: Place, end: Place)) -> RowPicture.Decoration.Selection? {
        guard index >= range.start.row, index <= range.end.row else { return nil }
        let start = index == range.start.row ? range.start.position : nil
        if index == range.end.row { return .init(start: start, end: document.text(ofRow: index).paintedEnd(range.end.position)) }
        // 停在下一行的行首（三击选中一行）、停在所有行之后（全选）：这一行的换行不算选中，行尾不多垫一格
        let stopsHere = index + 1 == range.end.row && range.end.position == .start
        return .init(start: start, end: stopsHere ? container.rows.rows[index].box.endPosition : nil)
    }

    // MARK: ⌘⇧↑ / ⌘⇧↓

    /// 选到最前面 / 最后面。只有终端里真选中了东西、而且焦点就在选区上时才有反应
    func extendToDocumentEdge(isForward: Bool) -> Bool {
        guard focus == .page, case .document(var current) = selection, let range else { return false }
        let text = document
        if !current.isDirectional {
            let (start, end) = (text.position(of: range.start), text.position(of: range.end))
            current = DocumentRange(base: isForward ? start : end, extent: isForward ? end : start, isDirectional: true)
        }
        // 往两头扩只会越扩越大：挪的是靠那一边的一端，不管它是不是起点
        let edge = isForward ? DocumentPosition.end : text.position(of: Place(row: 0, RowPosition(node: 0, offset: 0)))
        if isForward == (text.place(of: current.base) <= text.place(of: current.extent)) { current.extent = edge } else { current.base = edge }
        select(.document(current))
        return true
    }
}
