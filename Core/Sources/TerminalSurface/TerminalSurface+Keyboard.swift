import CoreGraphics
import InputLogic

/// 键盘和输入法
extension TerminalSurface {
    // MARK: 往程序里打字

    /// 键盘来的输入：发出去的同时把视口拉回底部 —— 往上翻着回滚区敲键盘，得能看见自己在敲什么。
    /// 引擎自动应答、鼠标上报、焦点上报不走这里，它们不该动视口
    func typeToTerminal(_ text: [UInt16]) {
        send(text, fromUser: true)
        wheelFilter.noteKeyboardInput(at: clock() * 1000)
        scrollToBottom()
    }

    func pasteToTerminal(_ text: [UInt16]) {
        guard let input = PasteText.encoded(text, bracketed: terminal.modes.bracketedPasteMode) else { return }
        typeToTerminal(input)
    }

    /// 选中了文字、或者点到窗口边距上之后，键盘不在终端手里：拿回来，顺带取消选区
    func reclaimKeyboard() {
        selection.reclaimKeyboard()
        requestFrame()
    }

    // MARK: 按键

    /// 按键按下。返回 true = 已经处理了，不要再交给输入法当文字输入
    public func keyDown(_ event: DOMKeyEvent) -> Bool {
        if selection.focus == .findField { return findFieldKeyDown(event) }
        guard !isComposing else { return false }
        let result = KeyEncoder.encode(event, applicationCursorKeys: terminal.modes.applicationCursorKeysMode)
        if result.reclaimsKeyboard { reclaimKeyboard() }
        if let output = result.output { typeToTerminal(output) }
        if result.pastesClipboard, let text = clipboardText().flatMap(InputFieldText.flattened) { pasteToTerminal(text) }
        return result.preventsDefault
    }

    public func keyUp(_ event: DOMKeyEvent) {
        if event.key == .named(.meta) { hover(nil) }
    }

    private func findFieldKeyDown(_ event: DOMKeyEvent) -> Bool {
        if event.modifiers.contains(.command) { return false }             // Cmd+G / Cmd+F 等交给菜单
        switch event.key {
        case .named(.escape): closeFind()
        case .named(.enter): find.step(event.modifiers.contains(.shift) ? .newer : .older)
        case .named(.tab) where !event.modifiers.contains(.control) && !find.isComposing: selection.focusTerminal()
        default: return false
        }
        requestFrame()
        return true
    }

    // MARK: 上屏的文字

    /// 上屏一段文字：普通字符、输入法选好的字、听写、表情面板
    public func insertText(_ text: [UInt16]) {
        switch selection.focus {
        case .findField:
            let isSingleKey = text.count == 1 && !find.isComposing
            selection.focusFindField()
            find.edit { if isSingleKey { $0.type(text) } else { $0.commit(text) } }
            requestFrame()
        case .terminal:
            selection.reclaimKeyboard()            // “全选”之后焦点还在输入框里，字照样进得来，选区随之取消
            if isComposing {
                endComposition(inserting: text)
            } else if let text = InputFieldText.flattened(text) {
                find.noteTerminalTyping()
                typeToTerminal(text)
            }
        case .page: break                          // 网页里没有输入框在等着接，浏览器就丢掉
        }
    }

    /// 选中查找框里的一段，接着送来的字替换它；`removing`：没有字要送来，直接删掉。键盘在别处时没有字可选
    public func selectFindText(_ range: Range<Int>, removing: Bool) {
        guard selection.focus == .findField, !find.isComposing else { return }
        selection.focusFindField()
        find.edit(reveals: removing) {
            $0.select(.init(base: range.lowerBound, extent: range.upperBound))
            if removing { $0.delete($0.selection, .insertion, canJoin: false, staysOpen: false) }
        }
        requestFrame()
    }

    /// 输入法的预编辑文字变了；空的 = 取消
    public func setMarkedText(_ text: [UInt16], selectedRange: Range<Int>) {
        switch selection.focus {
        case .findField:
            selection.focusFindField()
            find.edit { $0.setMarkedText(text, selectedRange: selectedRange) }
            requestFrame()
        case .terminal:
            if text.isEmpty {
                if isComposing { endComposition(inserting: []) }
            } else {
                selection.reclaimKeyboard()
                isComposing = true
                preedit = text
                requestRender()
            }
        case .page: break
        }
    }

    /// 组字被打断（点了鼠标、切走窗口、键盘换了输入框）：组到一半的字就地上屏。查找框里它本来就在，不用重搜
    public func finishComposition() {
        switch selection.focus {
        case .terminal where isComposing: endComposition(inserting: preedit)
        case .findField where find.isComposing: find.finishComposition()
        default: return
        }
        host?.surfaceFinishedComposition(self)
    }

    private func endComposition(inserting text: [UInt16]) {
        isComposing = false
        preedit = []
        requestRender()
        if !text.isEmpty {
            find.noteTerminalTyping()
            typeToTerminal(text)
        }
        scrollToBottom()
    }

    // MARK: 编辑命令

    /// 系统按键绑定来的命令（"moveLeft:"、"deleteWordBackward:" ……），以及撤销 / 重做（"undo:"、"redo:"）。
    /// 返回 false：没人认识它
    public func perform(editingCommand command: String) -> Bool {
        let name = command.hasSuffix(":") ? String(command.dropLast()) : command
        if name == "undo" || name == "redo" { return undo(isRedo: name == "redo") }
        switch selection.focus {
        case .terminal: return false
        case .page: return moveInPage(name)
        case .findField:
            defer { requestFrame() }
            selection.focusFindField()
            return find.edit(reveals: name != "selectAll") { $0.perform(name) }
        }
    }

    /// 撤销的总是查找框里打的字，撤销完焦点就到了查找框里。终端里敲的也占一步，可是早就发给程序了，只是键盘回到终端
    private func undo(isRedo: Bool) -> Bool {
        guard let outcome = find.edit(reveals: false, { $0.restore(isRedo: isRedo) }) else { return false }
        switch outcome {
        case .field(_, selection: _?): if find.isOpen { selection.focusFindField() } else { selection.clear() }
        case .field, .nothing: break
        case .terminal: selection.reclaimKeyboard()
        }
        requestFrame()
        return true
    }

    /// 选中终端里的文字之后焦点不在任何输入框里，⌘↑ / ⌘↓ 这时滚的是终端，加上 Shift 是把选区扩到头
    private func moveInPage(_ name: String) -> Bool {
        switch name {
        case "moveToBeginningOfDocument", "moveToEndOfDocument":
            guard selection.wasTerminalPressedLast else { return false }
            animateScroll(toTop: name == "moveToBeginningOfDocument")
        case "moveToBeginningOfDocumentAndModifySelection", "moveToEndOfDocumentAndModifySelection":
            let isForward = name == "moveToEndOfDocumentAndModifySelection"
            let previous = selection.selection
            guard selection.extendToDocumentEdge(isForward: isForward) else { return false }
            if selection.selection != previous { revealDocumentEdge(isForward: isForward) }
        default: return false
        }
        requestFrame()
        return true
    }
}
