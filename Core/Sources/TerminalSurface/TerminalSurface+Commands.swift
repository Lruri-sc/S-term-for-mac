import InputLogic
import TerminalEngine

/// 菜单命令
extension TerminalSurface {
    public func perform(_ command: Command) {
        switch command {
        case .copy: copy()
        case .paste: paste()
        case .selectAll: selectAll()
        case .clear: clear()
        case .fontBigger: changeFontSize(by: 1)
        case .fontSmaller: changeFontSize(by: -1)
        case .fontReset: changeFontSize(by: 0)
        case .find: openFind()
        case .findNext: if find.isOpen { find.step(.older) } else { openFind() }
        case .findPrevious: if find.isOpen { find.step(.newer) } else { openFind() }
        }
        requestFrame()
    }

    // MARK: 复制、粘贴、全选。焦点在查找框里时，这三个命令是对它说的

    private func copy() {
        let text = selectedUTF16
        if !text.isEmpty { host?.surface(self, writeClipboard: String(decoding: text, as: UTF16.self)) }
    }

    private func paste() {
        guard let text = clipboardText() else { return }
        if selection.focus == .findField { find.edit(reveals: false) { $0.paste(text) } } else { pasteToTerminal(text) }
    }

    func clipboardText() -> [UInt16]? {
        guard let text = host?.surfaceReadClipboard(self), !text.isEmpty else { return nil }
        return Array(text.utf16)
    }

    private func selectAll() {
        if selection.focus == .findField { find.edit(reveals: false) { $0.selectAll() } } else { selection.selectAll() }
    }

    // MARK: 清屏

    /// 回滚区和屏幕一起清掉，提示符所在的那一行留下来成为第一行。
    /// 备用屏里不动：那是全屏程序自己的画面，没有回滚可清
    private func clear() {
        let buffer = terminal.buffer.active
        guard !buffer.isAlternate else { return }
        if buffer.baseY == 0, buffer.cursorY == 0 {
            // 引擎的 clear() 在首行会直接返回，即便下面还有内容
            let normal = terminal.core.buffer
            for y in 1..<max(1, terminal.rows) { normal.lines.set(y, normal.getBlankLine()) }
        } else {
            terminal.clear()
        }
        rows.invalidateAll(keepingCache: true)     // 同一帧内可能又写满历史，不能靠下一帧的行数判断是否清过屏
        requestRender()
        scrollToBottom()
    }

    // MARK: 字号

    /// 在配置的字号上加减，只对这个窗口、这次运行有效，不写回配置文件；0 = 恢复
    private func changeFontSize(by delta: Double) {
        styles.changeFontSize(by: delta)
        measureWindow()
    }

    // MARK: 查找

    private func openFind() {
        settleRows()
        let selected = selection.focus == .findField ? [] : selection.copyText
        find.open(selectedText: selected)
        selection.focusFindField()                 // 终端里组到一半的字这时上屏，视口回到底部；之后才滚到命中的地方
        find.search()
    }

    func closeFind() {
        guard find.isOpen else { return }
        find.close()
        selection.focusTerminal()
    }
}
