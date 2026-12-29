import CoreGraphics
import InputLogic
import RowLayout
import TerminalEngine

/// 鼠标和滚轮。坐标都是 CSS px，可以落在窗口外面（拖动时会）。
///
/// 一次按下依次问三家：链接（Cmd+点击）、开了鼠标跟踪的程序、最后才是选中文字。
extension TerminalSurface {
    /// 松开时要不要算一次"点击"，看按下的东西还在不在。在同一行里重画过的一小段文字，点上去就不算数了
    enum ClickTarget {
        case page
        case terminal
        case row(id: Int)
        /// 行里带样式的一段文字
        case text(rowID: Int, version: Int)
    }

    private var mouseMode: MouseTrackingMode { MouseTrackingMode(rawValue: terminal.modes.mouseTrackingMode) ?? .none }

    /// 指针在终端容器里，而且没被查找条、提示挡着
    func isOverTerminal(_ x: Double, _ y: Double) -> Bool {
        container.viewport.container.contains(CGPoint(x: x, y: y)) && find.part(atX: x, y: y) == nil && !isOverNotice(x, y)
    }

    // MARK: 按下

    /// 坐标可以带小数；网页拿到的是取整之后的，链接和鼠标上报按那个算
    public func mouseDown(x: Double, y: Double, button: MouseButton, clickCount: Int, modifiers: KeyModifiers, at time: Double) {
        settleRows()
        container.layoutIfNeeded()
        let isInTerminal = isOverTerminal(x, y)
        clickTarget = isInTerminal ? target(atX: x, y: y) : .page
        selection.cancelPress()
        requestFrame()
        if isOverNotice(x, y) { return noticePress = button }

        if isInTerminal {
            if button == .left, modifiers.contains(.command), let link = linkFinder.link(atX: x.rounded(.down), y: y.rounded(.down)) {
                switch link.target {
                case .url(let url): host?.surface(self, openLink: url)
                case .file(let file): host?.surface(self, openFile: file)
                }
                return
            }
            let outcome = mouse.mouseDown(button.reported, modifiers: modifiers, mode: mouseMode) { cell(atX: x, y: y) }
            deliver(outcome)
            if outcome.preventsDefault { return selection.focusTerminal() }
        }
        guard button != .other else { return }
        selection.press(atX: x, y: y, clickCount: clickCount, isLeft: button == .left, extends: modifiers.contains(.shift), at: time)
    }

    private func target(atX x: Double, y: Double) -> ClickTarget {
        guard let index = container.pointing.row(atX: x, y: y) else { return .terminal }
        let row = rows.rows[index], origin = container.origin(ofRow: index)
        guard let offset = row.box.textIndex(atX: x - origin.x, y: y - origin.y), row.box.content.hasElement(at: offset) else { return .row(id: row.id) }
        return .text(rowID: row.id, version: row.version)
    }

    // MARK: 松开

    public func mouseUp(x: Double, y: Double, button: MouseButton, clickCount: Int, modifiers: KeyModifiers, at time: Double) {
        if button == noticePress {
            noticePress = nil
            if button == .left, isOverNotice(x, y) { dismissNotice() }
            return
        }
        let outcome = mouse.mouseUp(modifiers: modifiers, mode: mouseMode) { cell(atX: x, y: y) }
        deliver(outcome)
        if button == .left, !modifiers.contains(.control), isClick(endingAtX: x, y: y) { clicked() }
        clickTarget = nil
        selection.release(atX: x, y: y, isDefaultPrevented: outcome.preventsDefault)
        requestFrame()
    }

    private func isClick(endingAtX x: Double, y: Double) -> Bool {
        guard isOverTerminal(x, y) else { return false }
        switch clickTarget {
        case nil, .page: return false
        case .terminal: return true
        case .row(let id): return rows.index(of: id) != nil
        case .text(let id, let version): return rows.index(of: id).map { rows.rows[$0].version == version } ?? false
        }
    }

    /// 点一下终端，键盘就归它；选中了文字的话先留着选区
    private func clicked() {
        settleRows()
        if selection.plainText.isEmpty { selection.focusTerminal() }
    }

    // MARK: 移动

    /// held：按住的键（没按就是 nil）
    public func mouseMoved(x: Double, y: Double, held: MouseButton?, modifiers: KeyModifiers, at time: Double) {
        pointerLocation = CGPoint(x: x, y: y)
        refreshHover()
        let isInTerminal = isOverTerminal(x, y)
        if isInTerminal, modifiers.contains(.command) || hoveredLink != nil {
            hover(modifiers.contains(.command) ? linkFinder.link(atX: x.rounded(.down), y: y.rounded(.down)) : nil)
        }
        deliver(mouse.mouseMoved(isInsideContainer: isInTerminal, modifiers: modifiers, mode: mouseMode) { cell(atX: x, y: y) })

        guard held == .left else {
            if held == nil { selection.cancelPress() }         // 松开的消息丢了
            return
        }
        guard selection.press != nil else { return }
        requestFrame()
        if selection.drag(toX: x, y: y, at: time) { beginDragOut() }
    }

    /// 指针离开窗口
    public func mouseLeft() {
        pointerLocation = nil
        hover(nil)
    }

    // MARK: 悬停

    /// 画面动了但鼠标没动，指针底下的东西也可能换了
    func refreshHover() {
        guard let point = pointerLocation else { return }
        if hoveredLink != nil, !isOverTerminal(point.x, point.y) { hover(nil) }
        updatePointer()
    }

    func hover(_ link: LinkFinder.Link?) {
        let link = link.map { HoveredLink($0, in: rows) }
        guard link != hoveredLink else { return }
        hoveredLink = link
        updatePointer()
        requestFrame()
    }

    private func updatePointer() {
        guard let point = pointerLocation else { return }
        let new: Pointer
        switch isOverNotice(point.x, point.y) ? .padding : find.part(atX: point.x, y: point.y) {
        case .input: new = .text
        case .counter, .padding: new = .arrow
        case nil: new = hoveredLink != nil && isOverTerminal(point.x, point.y) ? .link : .text
        }
        guard new != pointer else { return }
        pointer = new
        host?.surface(self, setPointer: new)
    }

    var linkFinder: LinkFinder {
        LinkFinder(terminal: terminal, container: container) { [unowned self] in host?.surface(self, existingFileAmong: $0) }
    }

    // MARK: 右键

    /// 右键（或者按住 Control 点左键）按下之后紧接着调用。返回 true：弹出上下文菜单
    public func contextMenu(x: Double, y: Double, modifiers: KeyModifiers) -> Bool {
        if isOverNotice(x, y) { return false }
        selection.cancelPress()                    // 菜单弹出来之后收不到松开
        clickTarget = nil
        if isOverTerminal(x, y), MouseReporter.suppressesContextMenu(modifiers: modifiers, mode: mouseMode) { return false }
        selection.selectWordForContextMenu(atX: x, y: y)
        requestFrame()
        return true
    }

    // MARK: 滚轮

    /// 滚轮归谁
    enum WheelTarget { case terminal, findInput, nothing }

    /// deltaX / deltaY：CSS px，向右、向下为正。scrollsView：竖着划的才带动画面，横着划的只交给程序。
    /// continuesGesture：接着上一个事件，是同一次划动或者它后面的惯性。画面滚起来之后都归开始时指着的那一块，中途指针移走也不变；
    /// 交给程序、或者吃掉了的不算，指针移开就停
    public func wheel(x: Double, y: Double, deltaX: Double, deltaY: Double, scrollsView: Bool, continuesGesture: Bool, modifiers: KeyModifiers, at time: Double) {
        if !continuesGesture || wheelTarget == nil { wheelTarget = isOverTerminal(x, y) ? .terminal : find.part(atX: x, y: y) == .input ? .findInput : .nothing }
        guard wheelTarget == .terminal else {
            if wheelTarget == .findInput, deltaX != 0 {
                find.scrollField(to: find.scroll + Int((deltaX * container.viewport.scale).rounded()))
                requestFrame()
            }
            return
        }
        if wheelFilter.absorbsWheel(at: time * 1000) { return wheelTarget = nil }
        let outcome = mouse.wheel(deltaY, rowHeight: typesetter.metrics.rowHeight, modifiers: modifiers, mode: mouseMode,
                                  isAlternateScreen: terminal.buffer.active.isAlternate, applicationCursorKeys: terminal.modes.applicationCursorKeysMode) { cell(atX: x, y: y) }
        deliver(outcome)
        if outcome.preventsDefault { return wheelTarget = nil }
        guard scrollsView, deltaY != 0 else { return }
        smoothScroll = nil
        container.scroll(by: deltaY * container.viewport.scale)
        requestFrame()
    }

    // MARK: 上报

    private func deliver(_ outcome: MouseOutcome) {
        for input in outcome.input {
            switch input {
            case .text(let text): send(text, fromUser: false)
            case .legacyMouse(let report): host?.surface(self, sendLegacyMouse: report)
            }
        }
    }

    /// 指针在哪一格。拖到容器外面的先夹回容器里：出了界再去问"点在哪个字上"，答案永远是行首或行尾
    private func cell(atX pointX: Double, y pointY: Double) -> GridCell {
        container.layoutIfNeeded()
        let box = container.viewport.container, buffer = terminal.buffer.active, metrics = typesetter.metrics
        let x = max(box.minX, min(box.maxX - 1, pointX.rounded(.down))), y = max(box.minY, min(box.maxY - 1, pointY.rounded(.down)))
        let isCovered = find.part(atX: x, y: y) != nil
        let contentTop = box.minY - container.cssScrollTop
        let index = (isCovered ? nil : container.pointing.row(atX: x, y: y)) ?? Int(((y - contentTop) / metrics.rowHeight).rounded(.down))
        let row = max(0, min(terminal.rows - 1, index - buffer.baseY)), line = buffer.baseY + row
        guard line < rows.placedCount else { return GridCell(column: 0, row: row) }
        let origin = container.origin(ofRow: line)
        // 被查找条盖着，或者离得最近的是别的行（屏幕上方露出来的历史、行间的缝）：问不出点在这一行的哪个字上，按网格算
        let column = isCovered || container.pointing.nearest(toX: x, y: y).position.row != line ? Int(((x - origin.x) / metrics.columnWidth).rounded(.down))
            : rows.rows[line].box.column(atX: x - origin.x, y: y - origin.y, line: buffer.getLine(line), cols: terminal.cols)
        return GridCell(column: max(0, min(terminal.cols - 1, column)), row: row)
    }
}

private extension TerminalSurface.MouseButton {
    /// 侧键在网页里没有自己的编号，都当左键报
    var reported: InputLogic.MouseButton { InputLogic.MouseButton(rawValue: rawValue) ?? .left }
}

private extension RowContent {
    /// 这个字在网页里有没有自己的元素（带样式的一段、锚定行里的一段）；没有的话它直接躺在行里
    func hasElement(at offset: Int) -> Bool {
        switch layout {
        case .empty: return false
        case .anchored: return true
        case .flow(let nodes):
            var end = 0
            for node in nodes {
                end += node.text.count
                guard offset < end else { continue }
                if case .text(_, let style) = node { return style != .plain }
                return true
            }
            return false
        }
    }
}
