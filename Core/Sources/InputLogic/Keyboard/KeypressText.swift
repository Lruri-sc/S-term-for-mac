/// keydown 没人处理时，浏览器拿按键带的字符当文字插进输入框（网页里的 keypress）。
///
/// 平常打字，字符由系统的 insertText 回调给；按着 Ctrl 时系统不回调，Chromium 拿 NSEvent.characters 补上，
/// 所以原版里 Ctrl+Option+1 会打出 1，俄语布局的 Ctrl+ф 会打出 ф。
public enum KeypressText {
    /// typed 是解释这次按键时系统给的那一个字符；系统没给就传 nil，改用按键自己带的。返回 nil = 不插入。
    public static func inserted(by event: NativeKeyEvent, typed: [UInt16]? = nil) -> [UInt16]? {
        let modifiers = KeyModifiers(nsEventFlags: event.modifierFlags)
        let characters = typed ?? event.characters
        guard let first = characters.first else { return nil }
        if modifiers.contains(.command), !isBoldOrItalicShortcut(event, modifiers) { return nil }
        // 几个字符连在一起的（死键和后面的字母凑不成一个字）不做下面的检查
        if characters.count == 1 {
            if first.isASCIIControl || isFunctionKey(first) { return nil }
            if first < 0x80, modifiers.contains(.command) || (modifiers.contains(.control) && !modifiers.contains(.option)) { return nil }
        }
        return InputFieldText.flattened(characters)
    }

    /// 浏览器不管 Cmd 组合，只有 Cmd+B、Cmd+I 例外：留给输入框当加粗、斜体。先按字符认，不是拉丁字母的才按
    /// 物理键认，所以土耳其语布局上的 Cmd+ç（物理键是 B）会打出一个 ç。
    private static func isBoldOrItalicShortcut(_ event: NativeKeyEvent, _ modifiers: KeyModifiers) -> Bool {
        guard modifiers == .command, let first = event.characters.first else { return false }
        return first < 0x80 ? utf16("bBiI").contains(first) : ["KeyB", "KeyI"].contains(KeyCodeTable.codes[event.keyCode])
    }

    /// 方向键、F1 这些，AppKit 用私用区字符表示
    private static func isFunctionKey(_ character: UInt16) -> Bool { (0xF700...0xF7FF).contains(character) }
}
