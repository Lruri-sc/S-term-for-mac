/// 一次 keydown 的处理结果
public struct KeyDownResult: Equatable {
    /// 要发给程序的内容。nil = 原版不处理，交给系统和输入法（普通字符走 insertText，Cmd 组合走菜单）。
    public let output: [UInt16]?
    /// 是否先把键盘焦点拿回来并取消选区（reclaimKeyboard）。只按修饰键、Cmd 组合不动选区：
    /// Shift+点击要靠它扩选，Cmd+C 要靠它复制。
    public let reclaimsKeyboard: Bool
    /// Shift+Insert（PC 键盘才有这个键）：页面不处理，但浏览器自带粘贴。
    /// 剪贴板的文字先过 InputFieldText，再过 PasteText。
    public var pastesClipboard = false

    /// 对应 e.preventDefault()：为 true 时这次按键到此为止，不能再把它带的字符插进来（见 KeypressText）
    public var preventsDefault: Bool { output != nil }

    static let ignored = KeyDownResult(output: nil, reclaimsKeyboard: false)
}

/// 按键 → 终端字节序列。照 renderer.js 的 keydown 处理。
///
/// 查找框有焦点、输入法正在预编辑时，原版在这之前就返回了，调用方不要走到这里。
public enum KeyEncoder {
    /// applicationCursorKeys 是引擎的 DECCKM 状态（\e[?1h）
    public static func encode(_ event: DOMKeyEvent, applicationCursorKeys: Bool) -> KeyDownResult {
        if event.modifiers == .command, case .named(let key) = event.key, let control = lineEditing[key] {
            return KeyDownResult(output: [control], reclaimsKeyboard: true)
        }
        if event.modifiers.contains(.command) || isModifierKey(event.key) { return .ignored }
        let output = controlCharacter(for: event)
            ?? metaSequence(for: event)
            ?? editingSequence(for: event, applicationCursorKeys: applicationCursorKeys)
        let pastes = output == nil && event.code == "Insert" && event.modifiers == .shift
        return KeyDownResult(output: output, reclaimsKeyboard: true, pastesClipboard: pastes)
    }

    private static func isModifierKey(_ key: DOMKey) -> Bool {
        guard case .named(let name) = key else { return false }
        switch name {
        case .shift, .control, .alt, .meta, .capsLock, .fn, .scrollLock: return true
        default: return false
        }
    }

    /// Ctrl + 键 → 控制字符。没有对应的（Ctrl+逗号、西里尔字母）返回 nil，交还系统。
    private static func controlCharacter(for event: DOMKeyEvent) -> [UInt16]? {
        guard event.modifiers.contains(.control), !event.modifiers.contains(.option),
              case .character(let scalar) = event.key else { return nil }
        // 取小写之后的第一个码元：土耳其布局的 İ 小写是 i 加一个组合点，也算 Ctrl+I
        if let letter = String(scalar).lowercased().utf16.first, (0x61...0x7A).contains(letter) { return [letter - 0x60] }
        switch scalar {
        case " ", "@", "2": return [0x00]
        case "[", "3": return [0x1B]
        case "\\", "4": return [0x1C]
        case "]", "5": return [0x1D]
        case "^", "6": return [0x1E]
        case "_", "7", "/": return [0x1F]
        case "8": return [0x7F]
        default: return nil
        }
    }

    /// Option 当 Meta：发 ESC 加这个键本来的字符。按物理键取，因为 key 已经是 Option 组合出的特殊字符（Option+S = ß）。
    private static func metaSequence(for event: DOMKeyEvent) -> [UInt16]? {
        guard event.modifiers.contains(.option), !event.modifiers.contains(.control) else { return nil }
        guard let character = ansiCharacter(code: event.code, shift: event.modifiers.contains(.shift)) else { return nil }
        return [escape, character]
    }

    /// 美式布局下这个物理键的字符；不是打字的键返回 nil
    private static func ansiCharacter(code: String, shift: Bool) -> UInt16? {
        let units = Array(code.utf16)
        if units.count == 4, code.hasPrefix("Key"), (0x41...0x5A).contains(units[3]) { return shift ? units[3] : units[3] + 0x20 }
        guard let pair = ansiPunctuation[code] else { return nil }
        return Array(pair.utf16)[shift ? 1 : 0]
    }

    /// 物理键 → 不按 / 按住 Shift 时的字符
    private static let ansiPunctuation: [String: String] = [
        "Minus": "-_", "Equal": "=+", "BracketLeft": "[{", "BracketRight": "]}", "Backslash": "\\|", "Semicolon": ";:",
        "Quote": "'\"", "Comma": ",<", "Period": ".>", "Slash": "/?", "Backquote": "`~", "Space": "  ",
        "Digit1": "1!", "Digit2": "2@", "Digit3": "3#", "Digit4": "4$", "Digit5": "5%",
        "Digit6": "6^", "Digit7": "7&", "Digit8": "8*", "Digit9": "9(", "Digit0": "0)"
    ]

    private static func editingSequence(for event: DOMKeyEvent, applicationCursorKeys: Bool) -> [UInt16]? {
        guard case .named(let key) = event.key else { return nil }
        let modifiers = event.modifiers
        // 光按 Option 时照 Terminal.app 的惯例发 ESC b / ESC f：zsh、bash、fish 默认就绑了按词跳
        if modifiers == .option {
            if key == .arrowLeft { return utf16("\u{1B}b") }
            if key == .arrowRight { return utf16("\u{1B}f") }
        }
        let parameter = xtermParameter(modifiers)
        if let final = cursorKeys[key] {
            if parameter > 1 { return utf16("\u{1B}[1;\(parameter)\(final)") }
            return utf16((applicationCursorKeys ? "\u{1B}O" : "\u{1B}[") + final)
        }
        if let final = pfKeys[key] {
            return utf16(parameter > 1 ? "\u{1B}[1;\(parameter)\(final)" : "\u{1B}O\(final)")
        }
        if let number = tildeKeys[key] {
            return utf16(parameter > 1 ? "\u{1B}[\(number);\(parameter)~" : "\u{1B}[\(number)~")
        }
        let option = modifiers.contains(.option)
        switch key {
        // Shift+回车发 Ctrl+J：能写好几行的输入框拿它换行，shell、编辑器里它就是回车，打字时 Shift 松晚了也不碍事
        case .enter: return option ? [escape, 0x0D] : modifiers == .shift ? [0x0A] : [0x0D]
        case .backspace: return option ? [escape, 0x7F] : [0x7F]
        case .tab: return modifiers.contains(.shift) ? utf16("\u{1B}[Z") : [0x09]
        case .escape: return [escape]
        default: return nil
        }
    }

    /// xterm 的修饰键参数：Shift=1 Option=2 Ctrl=4 相加再加 1
    private static func xtermParameter(_ modifiers: KeyModifiers) -> Int {
        1 + (modifiers.contains(.shift) ? 1 : 0) + (modifiers.contains(.option) ? 2 : 0) + (modifiers.contains(.control) ? 4 : 0)
    }

    private static let escape: UInt16 = 0x1B

    /// Mac 上编辑一行文字的习惯：Cmd+← 到行首，Cmd+→ 到行尾，Cmd+⌫ 删掉整行。
    /// 发的是命令行里做这三件事的 Ctrl+A、Ctrl+E、Ctrl+U，和 iTerm2、Ghostty 一样
    private static let lineEditing: [NamedKey: UInt16] = [.arrowLeft: 0x01, .arrowRight: 0x05, .backspace: 0x15]

    private static let cursorKeys: [NamedKey: String] = [
        .arrowUp: "A", .arrowDown: "B", .arrowRight: "C", .arrowLeft: "D", .home: "H", .end: "F"
    ]
    private static let pfKeys: [NamedKey: String] = [.f1: "P", .f2: "Q", .f3: "R", .f4: "S"]
    private static let tildeKeys: [NamedKey: Int] = [
        .insert: 2, .delete: 3, .pageUp: 5, .pageDown: 6,
        .f5: 15, .f6: 17, .f7: 18, .f8: 19, .f9: 20, .f10: 21, .f11: 23, .f12: 24
    ]
}
