import AppKit
import TerminalSurface

/// 系统输入法、听写、表情面板都从这里进来
extension TerminalView: NSTextInputClient {
    func insertText(_ string: Any, replacementRange: NSRange) {
        keys.insertText(Array(Self.plainText(string).utf16))
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let text = Array(Self.plainText(string).utf16)
        let start = selectedRange.location == NSNotFound ? text.count : min(selectedRange.location, text.count)
        let end = selectedRange.location == NSNotFound ? text.count : min(NSMaxRange(selectedRange), text.count)
        keys.setMarkedText(text, selection: start..<max(start, end))
        inputContext?.invalidateCharacterCoordinates()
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
        guard range.location != NSNotFound, range.location < text.count, range.length > 0 else { return nil }
        let end = min(text.count, range.location + range.length)
        actualRange?.pointee = NSRange(location: range.location, length: end - range.location)
        return NSAttributedString(string: String(decoding: text[range.location..<end], as: UTF16.self))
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
