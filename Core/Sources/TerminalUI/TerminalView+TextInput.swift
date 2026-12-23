import AppKit
import TerminalSurface

/// 系统输入法、听写、表情面板都从这里进来
extension TerminalView: NSTextInputClient {
    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = Array(Self.plainText(string).utf16)
        selectForReplacement(replacementRange, by: text)
        keys.insertText(text)
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let text = Array(Self.plainText(string).utf16)
        selectForReplacement(replacementRange, by: text)
        keys.setMarkedText(text, selection: selectedRange.clamped(to: text.count))
        inputContext?.invalidateCharacterCoordinates()
    }

    /// 输入法要换掉查找框里已有的一段（日文再变换、听写改错）：先选中它，送来的字自然替换它；送来空的就是要删掉它。
    /// 正在组字的话不用管，换的总是正在组的那段
    private func selectForReplacement(_ range: NSRange, by text: [UInt16]) {
        guard range.location != NSNotFound, !keys.hasMarkedText else { return }
        surface.selectFindText(range.clamped(to: surface.textInput.text.count), removing: text.isEmpty)
    }

    func unmarkText() { keys.unmarkText() }
    func hasMarkedText() -> Bool { keys.hasMarkedText }

    func markedRange() -> NSRange {
        guard keys.hasMarkedText else { return NSRange(location: NSNotFound, length: 0) }
        return NSRange(location: surface.textInput.selection.lowerBound, length: keys.markedText.count)
    }

    func selectedRange() -> NSRange {
        let base = surface.textInput.selection
        guard keys.hasMarkedText else { return NSRange(location: base.lowerBound, length: base.count) }
        return NSRange(location: base.lowerBound + keys.markedSelection.lowerBound, length: keys.markedSelection.count)
    }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        let input = surface.textInput
        var text = input.text
        if keys.hasMarkedText { text.insert(contentsOf: keys.markedText, at: input.selection.lowerBound) }
        // 问插入点前一个字的输入法，在开头会问到 -1
        guard range.location >= 0, range.location < text.count, range.length > 0 else { return nil }
        let found = range.clamped(to: text.count)
        actualRange?.pointee = NSRange(found)
        return NSAttributedString(string: String(decoding: text[found], as: UTF16.self))
    }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] {
        [.underlineStyle, .underlineColor, .markedClauseSegment]
    }

    /// 候选框贴着这个矩形弹出来
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let window else { return .zero }
        actualRange?.pointee = range
        return window.convertToScreen(convert(surface.textInput.caretRect, to: nil))
    }

    func characterIndex(for point: NSPoint) -> Int { NSNotFound }

    override func doCommand(by selector: Selector) {
        if !keys.doCommand(selector) { _ = surface.perform(editingCommand: NSStringFromSelector(selector)) }
    }

    /// 弹右键菜单时不给输入上下文，否则系统会往菜单里加"自动填充"
    override var inputContext: NSTextInputContext? { isShowingContextMenu ? nil : super.inputContext }

    private static func plainText(_ string: Any) -> String {
        (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
    }
}

private extension NSRange {
    /// 外面给的范围什么数都可能有，收进长度为 `count` 的文字里；`NSNotFound` 算末尾
    func clamped(to count: Int) -> Range<Int> {
        let start = max(0, min(location, count))
        return start..<start + max(0, min(length, count - start))
    }
}
