import InputLogic

/// 查找框的内容：文字、选区、输入法正在组的字、撤销。单行，不管画也不管坐标。
///
/// 编辑规则照 Blink 在 mac 上的行为（selection_modifier.cc、typing_command.cc），键盘命令在 TextFieldModel+Commands。
struct TextFieldModel {
    struct Selection: Equatable {
        /// 键盘扩选时不动的一端
        var base: Int
        var extent: Int
        /// 用鼠标、全选选出来的没有方向：接着按 Shift+方向键时，往哪边扩哪边就是动的那一端
        var isDirectional = false

        var start: Int { min(base, extent) }
        var end: Int { max(base, extent) }
        var isRange: Bool { base != extent }
        var range: Range<Int> { start..<end }

        init(base: Int, extent: Int, isDirectional: Bool = false) {
            (self.base, self.extent, self.isDirectional) = (base, extent, isDirectional)
        }
        init(caret offset: Int) { self.init(base: offset, extent: offset) }
    }

    private(set) var text: [UInt16] = []
    private(set) var selection = Selection(caret: 0)
    /// 输入法还没上屏的那一段在 `text` 里的范围
    private(set) var markedRange: Range<Int>?
    /// 内容改过几次。换成一样的字也算：浏览器照样发 input 事件
    private(set) var revision = 0
    var history = EditHistory()
    var killRing = KillRing()

    private var state: EditHistory.State { .init(text: text, selection: selection) }

    // MARK: 选区

    mutating func select(_ new: Selection) {
        // 组字的时候选区跟着输入法走，不算用户挪了插入点
        if markedRange == nil { history.closeStep() }
        place(new)
    }

    mutating func selectAll() { select(Selection(base: 0, extent: text.count)) }

    private mutating func place(_ new: Selection) {
        let clamped = Selection(base: max(0, min(text.count, new.base)), extent: max(0, min(text.count, new.extent)), isDirectional: new.isDirectional)
        if clamped.range != selection.range { killRing.endSequence() }
        selection = clamped
    }

    // MARK: 程序直接改内容

    /// 整个换掉（选中一段文字后按 Cmd+F），插入点放在末尾
    mutating func setText(_ new: [UInt16]) {
        guard new != text else { return }
        replaceAll(new)
        place(Selection(caret: new.count))
        history.contentReplaced()
    }

    /// 粘贴：原版走 setRangeText，浏览器不当作用户编辑，所以不能撤销。只有一行，连着的换行合成一个空格
    mutating func paste(_ pasted: [UInt16]) {
        let isLineBreak = { (unit: UInt16) in unit == 0x0A || unit == 0x0D }
        let new = pasted.indices.compactMap { index -> UInt16? in
            guard isLineBreak(pasted[index]) else { return pasted[index] }
            return index > 0 && isLineBreak(pasted[index - 1]) ? nil : 0x20
        }
        replace(selection.range, with: new)
        history.contentReplaced()
    }

    /// 拖进来的文字：插在落点，插完处于选中状态
    mutating func drop(_ new: [UInt16], at offset: Int) {
        select(Selection(caret: offset))
        let before = state
        insertDropped(new, at: offset, from: before)
    }

    /// 选中的那段在框里拖到了别处。`isWord`：双击选出来的，新的地方两边没有空格就补上
    mutating func moveSelection(to offset: Int, isWord: Bool) {
        let before = state, moved = Array(text[selection.range])
        let removed = SmartSpacing.removal(of: selection.range, from: text)
        replace(removed, with: [])
        let target = offset <= removed.lowerBound ? offset : max(removed.lowerBound, offset - removed.count)
        insertDropped(isWord ? SmartSpacing.spaced(moved, at: target, in: text) : moved, at: target, from: before)
    }

    private mutating func insertDropped(_ new: [UInt16], at offset: Int, from before: EditHistory.State) {
        replace(offset..<offset, with: new)
        place(Selection(base: offset, extent: offset + new.count))
        history.record(.insertion, canJoin: false, staysOpen: false, from: before, to: state)
    }

    // MARK: 打字

    /// 一个按键打出来的字
    mutating func type(_ new: [UInt16]) {
        guard let new = InputFieldText.flattened(new) else { return }
        insert(new, staysOpen: true)
    }

    /// 输入法、表情面板、听写送来的文字；正在组的字由它替换
    mutating func commit(_ new: [UInt16]) {
        let new = InputFieldText.flattened(new) ?? []
        if let marked = markedRange {
            replace(marked, with: new)
            history.record(.insertion, staysOpen: false, from: state, to: state)
        } else if !new.isEmpty {
            insert(new, staysOpen: false)
        }
    }

    private mutating func insert(_ new: [UInt16], staysOpen: Bool) {
        let before = state
        replace(selection.range, with: new)
        history.record(.insertion, staysOpen: staysOpen, from: before, to: state)
    }

    /// 替换之后插入点停在新内容的后面。正在组的字到此为止
    private mutating func replace(_ range: Range<Int>, with new: [UInt16]) {
        text.replaceSubrange(range, with: new)
        markedRange = nil
        revision += 1
        place(Selection(caret: range.lowerBound + new.count))
    }

    private mutating func replaceAll(_ new: [UInt16]) {
        text = new
        markedRange = nil
        revision += 1
    }

    /// 输入法正在组的字：直接放进内容里，`selectedRange` 是插入点在这段字里的位置。空的 = 取消
    mutating func setMarkedText(_ marked: [UInt16], selectedRange: Range<Int>) {
        guard !marked.isEmpty || markedRange != nil else { return }
        let before = state
        let start = markedRange?.lowerBound ?? selection.start
        replace(markedRange ?? selection.range, with: marked)
        markedRange = marked.isEmpty ? nil : start..<start + marked.count
        place(Selection(base: start + min(selectedRange.lowerBound, marked.count), extent: start + min(selectedRange.upperBound, marked.count)))
        history.record(.insertion, staysOpen: !marked.isEmpty, from: before, to: state)
    }

    /// 焦点离开了：组到一半的字留下来，成了普通文字
    mutating func finishComposition() {
        markedRange = nil
        history.closeStep()
    }

    // MARK: 删除

    /// 删掉 `range`。`canJoin` 为 false 时一定另起一步
    mutating func delete(_ range: Selection, _ kind: EditHistory.Kind, canJoin: Bool, staysOpen: Bool = true) {
        guard range.isRange else { return }
        let before = EditHistory.State(text: text, selection: range)
        replace(range.range, with: [])
        history.record(kind, canJoin: canJoin, staysOpen: staysOpen, from: before, to: state)
    }

    // MARK: 撤销

    /// 撤销或者重做。返回 nil：没有可撤销的
    mutating func restore(isRedo: Bool) -> EditHistory.Outcome? {
        let outcome = isRedo ? history.redo() : history.undo()
        if case .field(let text, let selection)? = outcome {
            replaceAll(text ?? self.text)
            place(selection ?? self.selection)
        }
        return outcome
    }
}

/// 剪掉的文字（Ctrl+K、Option+Delete 这些）攒在这里，Ctrl+Y 贴回来。连着剪的接成一段
struct KillRing {
    private(set) var text: [UInt16] = []
    private var isOpen = false

    mutating func append(_ killed: ArraySlice<UInt16>) {
        text = isOpen ? text + killed : Array(killed)
        isOpen = true
    }

    mutating func endSequence() { isOpen = false }
}
