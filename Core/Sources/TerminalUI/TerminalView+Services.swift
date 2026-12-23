import AppKit
import TerminalSurface

/// 系统"服务"菜单、编辑菜单的标准动作、辅助功能
extension TerminalView: NSServicesMenuRequestor {
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        let canSend = sendType == nil || (sendType == .string && !surface.selectedText.isEmpty)
        let canReceive = returnType == nil || (returnType == .string && surface.acceptsText)
        if canSend, canReceive, sendType != nil || returnType != nil { return self }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard types.contains(.string), !surface.selectedText.isEmpty else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(surface.selectedText, forType: .string)
    }

    func readSelection(from pasteboard: NSPasteboard) -> Bool {
        guard let text = pasteboard.string(forType: .string) else { return false }
        keys.commitMarkedText()
        surface.insertText(Array(text.utf16))
        return true
    }

    // 编辑菜单里的撤销、重做
    @objc func undo(_ sender: Any?) { _ = surface.perform(editingCommand: "undo:") }
    @objc func redo(_ sender: Any?) { _ = surface.perform(editingCommand: "redo:") }

    // 不经过菜单、由系统或别的程序沿响应链发来的标准动作
    @objc func copy(_ sender: Any?) { surface.perform(.copy) }
    @objc func paste(_ sender: Any?) { surface.perform(.paste) }
    override func selectAll(_ sender: Any?) { surface.perform(.selectAll) }
}

extension TerminalView {
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { surface.isFindFieldFocused ? .textField : .textArea }
    /// 右上角的提示是画出来的，旁白只能从这里知道
    override func accessibilityLabel() -> String? { surface.notice.isEmpty ? super.accessibilityLabel() : surface.notice.joined(separator: "\n") }
    override func accessibilityValue() -> Any? { surface.accessibleText }
    override func accessibilitySelectedText() -> String? { surface.selectedText }
    override func accessibilitySelectedTextRange() -> NSRange { NSRange(surface.textInput.selection) }
    override func accessibilityNumberOfCharacters() -> Int { surface.accessibleText.utf16.count }

    /// 键盘进出查找框、框里的插入点动了：让旁白重新念
    func announceFindField() {
        let isInFindField = surface.isFindFieldFocused
        guard isInFindField || wasInFindField else { return }
        NSAccessibility.post(element: self, notification: isInFindField == wasInFindField ? .valueChanged : .focusedUIElementChanged)
        wasInFindField = isInFindField
    }
}
