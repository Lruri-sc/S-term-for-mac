import CoreGraphics
import RowLayout

/// 鼠标选字。规则照 Blink 的 selection_controller.cc 和 mouse_event_manager.cc
extension SelectionController {
    // MARK: 命中

    /// 鼠标选字时指着哪个插入位置。查找条浮在上面：输入框、计数有自己的位置，它们之外的地方归底下的行
    private func documentPoint(atX x: Double, y: Double) -> TextPoint<Place> {
        switch find.part(atX: x, y: y) {
        case .input: return TextPoint(position: document.findBarPlace)
        case .counter: return TextPoint(position: document.counterPlace(offset: find.counterOffset(atX: x)))
        case .padding, nil: return container.pointing.nearest(toX: x, y: y)
        }
    }

    private func fieldPoint(atX x: Double, y: Double) -> TextPoint<Int> { TextPoint(position: find.fieldOffset(atX: x, y: y)) }

    private var fieldText: FieldText { FieldText(text: find.field.text) }

    /// 指着选中的文字
    func contains(atX x: Double, y: Double) -> Bool {
        if find.part(atX: x, y: y) == .input {
            let selected = find.field.selection
            return isInFindField && selected.isRange && (selected.start...selected.end).contains(fieldPoint(atX: x, y: y).position)
        }
        guard let range else { return false }
        let text = document, place = documentPoint(atX: x, y: y).position
        return text.canonical(range.start) <= place && place <= text.canonical(range.end)
    }

    // MARK: 按下

    func press(atX x: Double, y: Double, clickCount: Int, isLeft: Bool, extends: Bool, at time: Double) {
        container.layoutIfNeeded()
        autoscroll = nil
        let isInField = find.part(atX: x, y: y) == .input
        wasTerminalPressedLast = find.part(atX: x, y: y) == nil && container.viewport.container.contains(CGPoint(x: x, y: y))
        if isInField { moveFocusToFindField() } else { focusPage() }

        let point = container.viewport.snapped(CGPoint(x: x, y: y))
        let isSingle = clickCount == 1 || !isLeft, extends = isSingle && extends
        var press = MousePress(isLeft: isLeft, point: point, time: time, isInSelection: isSingle && !extends && contains(atX: point.x, y: point.y),
                               mayDragText: isSingle && !extends)
        if isSingle {
            press.isOnCaret = isInField && isInFindField && fieldRange == SelectionRange(caret: fieldPoint(atX: x, y: y).position)
            if !press.isInSelection {
                if !(extends && extendSelection(toX: x, y: y, isInField: isInField)) { placeCaret(atX: x, y: y, isInField: isInField, by: .character) }
                press.progress = hasRange ? .extended : .caret
            }
        } else if clickCount == 2, hasRange {
            press.progress = .extended                         // 上一次单击选中过东西（Shift+点击）的话，双击不改它
        } else {
            select(clickCount == 2 ? .word : .paragraph, atX: x, y: y, isInField: isInField)
            press.progress = hasRange ? .extended : .caret
        }
        self.press = press
    }

    /// 选中了东西，不管在终端里还是查找框里
    private var hasRange: Bool { selection == .findField ? find.field.selection.isRange : !isCollapsed }

    /// `granularity`：从这里接着拖的话按什么扩
    @discardableResult private func placeCaret(atX x: Double, y: Double, isInField: Bool, by granularity: Granularity) -> Bool {
        isInField ? setField(SelectionRange(caret: fieldPoint(atX: x, y: y).position), by: granularity)
                  : set(SelectionRange(caret: documentPoint(atX: x, y: y)), by: granularity)
    }

    private func select(_ granularity: Granularity, atX x: Double, y: Double, isInField: Bool) {
        if isInField {
            setField(SelectionRange(selecting: granularity, at: fieldPoint(atX: x, y: y), in: fieldText), by: granularity)
        } else {
            set(SelectionRange(selecting: granularity, at: documentPoint(atX: x, y: y), in: document), by: granularity)
        }
    }

    /// Shift+按下：在选区所在的那块地方里扩，出不了输入框。返回 false：没有选区可扩
    private func extendSelection(toX x: Double, y: Double, isInField: Bool) -> Bool {
        switch selection {
        case .none: return false
        case .terminalInput: break
        case .document(let range):
            set(places(of: range).extended(toInclude: documentPoint(atX: x, y: y), by: granularity, in: document), by: granularity)
        case .findField:
            var point = fieldPoint(atX: x, y: y)
            if !isInField { point.position = documentPoint(atX: x, y: y).position < document.findBarPlace ? 0 : find.field.text.count }
            // 选区变了，焦点就跟着回到输入框里
            if setField(fieldRange.extended(toInclude: point, by: fieldGranularity, in: fieldText), by: fieldGranularity) { moveFocusToFindField() }
        }
        return true
    }

    // MARK: 拖动

    /// 按住左键移动。返回 true：该把选中的文字拖出去了
    func drag(toX x: Double, y: Double, at time: Double) -> Bool {
        guard let press, press.isLeft else { return false }
        if press.mayDragText, press.isInSelection, time - press.time >= MousePress.textDragDelay {
            let scale = container.viewport.scale
            return max(abs((x - press.point.x) * scale), abs((y - press.point.y) * scale)) >= MousePress.textDragDistance
        }
        self.press?.mayDragText = false                        // 按下就立刻划走，是想重新选一段
        if press.progress != .extended { updateSelection(draggedToX: press.point.x, y: press.point.y) }
        updateSelection(draggedToX: x, y: y)
        beginAutoscroll(atX: x, y: y)
        return false
    }

    /// 插入点一换地方，就又回到"刚放下插入点"的样子，下一次移动还是放插入点而不是扩选区。
    /// 所以按在选区里马上划走时，插入点一直跟着指针走，选不上字 —— 原版就是这样
    func updateSelection(draggedToX x: Double, y: Double) {
        guard var press else { return }
        let isExtending = press.progress == .extended, hasChanged: Bool
        switch selection {
        case .document(let range) where focus == .page:
            hasChanged = isExtending ? set(places(of: range).dragged(to: documentPoint(atX: x, y: y), by: granularity, in: document), by: granularity)
                                     : placeCaret(atX: x, y: y, isInField: false, by: granularity)
        case .findField where focus == .findField:
            hasChanged = isExtending ? setField(fieldRange.dragged(to: fieldPoint(atX: x, y: y), by: fieldGranularity, in: fieldText), by: fieldGranularity)
                                     : placeCaret(atX: x, y: y, isInField: true, by: fieldGranularity)
        default: return
        }
        press.progress = !hasChanged || hasRange ? .extended : .caret
        self.press = press
    }

    // MARK: 松开

    /// `isDefaultPrevented`：页面已经把这次松开当鼠标上报处理了
    func release(atX x: Double, y: Double, isDefaultPrevented: Bool) {
        autoscroll = nil
        guard let press else { return }
        self.press = nil
        // 按在选区里又原地松开：这时才取消选区
        guard !isDefaultPrevented, press.isInSelection, press.progress != .extended, container.viewport.snapped(CGPoint(x: x, y: y)) == press.point else { return }
        if find.part(atX: x, y: y) == .input { setField(SelectionRange(caret: fieldPoint(atX: x, y: y).position), by: .character) } else { clear() }
    }

    /// 按住的过程被打断：开始往外拖文字，或者弹出了右键菜单
    func cancelPress() {
        press = nil
        autoscroll = nil
    }

    // MARK: 右键

    /// 在文字上点右键：没点在选区里、也没点在插入点上的话，先选中那个词
    func selectWordForContextMenu(atX x: Double, y: Double) {
        guard press?.isOnCaret != true, !contains(atX: x, y: y) else { return }
        let isInField = find.part(atX: x, y: y) == .input
        if isInField ? !find.field.text.isEmpty : isOverText(atX: x, y: y) { select(.word, atX: x, y: y, isInField: isInField) }
    }

    private func isOverText(atX x: Double, y: Double) -> Bool {
        if let part = find.part(atX: x, y: y) { return part == .counter }
        guard let index = container.pointing.row(atX: x, y: y) else { return false }
        let origin = container.origin(ofRow: index), box = container.rows.rows[index].box
        guard box.content.layout == .empty else { return box.textIndex(atX: x - origin.x, y: y - origin.y) != nil }
        return CGRect(origin: origin, size: CGSize(width: box.typesetter.builder.spacesWidth(1), height: box.height)).contains(CGPoint(x: x, y: y))
    }
}
