// 照抄 Chromium 152：ui/events/keycodes/dom/dom_code_data.inc 的 mac 那一列，和
// ui/events/keycodes/keyboard_code_conversion_mac.mm 里的 DomKeyFromKeyCode / DomKeyFromNsCharCode。
enum KeyCodeTable {
    /// NSEvent.keyCode → KeyboardEvent.code
    static let codes: [UInt16: String] = [
        0x00: "KeyA", 0x01: "KeyS", 0x02: "KeyD", 0x03: "KeyF", 0x04: "KeyH", 0x05: "KeyG", 0x06: "KeyZ", 0x07: "KeyX",
        0x08: "KeyC", 0x09: "KeyV", 0x0B: "KeyB", 0x0C: "KeyQ", 0x0D: "KeyW", 0x0E: "KeyE", 0x0F: "KeyR", 0x10: "KeyY",
        0x11: "KeyT", 0x1F: "KeyO", 0x20: "KeyU", 0x22: "KeyI", 0x23: "KeyP", 0x25: "KeyL", 0x26: "KeyJ", 0x28: "KeyK",
        0x2D: "KeyN", 0x2E: "KeyM",

        0x12: "Digit1", 0x13: "Digit2", 0x14: "Digit3", 0x15: "Digit4", 0x17: "Digit5", 0x16: "Digit6", 0x1A: "Digit7",
        0x1C: "Digit8", 0x19: "Digit9", 0x1D: "Digit0",

        0x18: "Equal", 0x1B: "Minus", 0x1E: "BracketRight", 0x21: "BracketLeft", 0x27: "Quote", 0x29: "Semicolon",
        0x2A: "Backslash", 0x2B: "Comma", 0x2C: "Slash", 0x2F: "Period", 0x32: "Backquote",

        0x24: "Enter", 0x30: "Tab", 0x31: "Space", 0x33: "Backspace", 0x35: "Escape",
        0x72: "Insert", 0x73: "Home", 0x74: "PageUp", 0x75: "Delete", 0x77: "End", 0x79: "PageDown",
        0x7B: "ArrowLeft", 0x7C: "ArrowRight", 0x7D: "ArrowDown", 0x7E: "ArrowUp", 0x6E: "ContextMenu",

        0x36: "MetaRight", 0x37: "MetaLeft", 0x38: "ShiftLeft", 0x39: "CapsLock", 0x3A: "AltLeft", 0x3B: "ControlLeft",
        0x3C: "ShiftRight", 0x3D: "AltRight", 0x3E: "ControlRight",

        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4", 0x60: "F5", 0x61: "F6", 0x62: "F7", 0x64: "F8", 0x65: "F9", 0x6D: "F10",
        0x67: "F11", 0x6F: "F12", 0x69: "F13", 0x6B: "F14", 0x71: "F15", 0x6A: "F16", 0x40: "F17", 0x4F: "F18", 0x50: "F19", 0x5A: "F20",

        0x47: "NumLock", 0x41: "NumpadDecimal", 0x43: "NumpadMultiply", 0x45: "NumpadAdd", 0x4B: "NumpadDivide", 0x4C: "NumpadEnter",
        0x4E: "NumpadSubtract", 0x51: "NumpadEqual", 0x5F: "NumpadComma",
        0x52: "Numpad0", 0x53: "Numpad1", 0x54: "Numpad2", 0x55: "Numpad3", 0x56: "Numpad4", 0x57: "Numpad5", 0x58: "Numpad6",
        0x59: "Numpad7", 0x5B: "Numpad8", 0x5C: "Numpad9",

        // ISO 键盘左 Shift 旁边多出来的键、JIS 键盘的几个键
        0x0A: "IntlBackslash", 0x5D: "IntlYen", 0x5E: "IntlRo", 0x66: "Lang2", 0x68: "Lang1",

        0x48: "AudioVolumeUp", 0x49: "AudioVolumeDown", 0x4A: "AudioVolumeMute"
    ]

    static let eisu: UInt16 = 0x66
    static let kana: UInt16 = 0x68

    /// 不产生字符的键：按物理位置定 key
    static let namedKeys: [UInt16: NamedKey] = [
        0x24: .enter, 0x4C: .enter, 0x30: .tab, 0x33: .backspace, 0x35: .escape,
        0x36: .meta, 0x37: .meta, 0x38: .shift, 0x3C: .shift, 0x39: .capsLock, 0x3A: .alt, 0x3D: .alt, 0x3B: .control, 0x3E: .control, 0x3F: .fn,
        0x48: .audioVolumeUp, 0x49: .audioVolumeDown, 0x4A: .audioVolumeMute,
        0x7A: .f1, 0x78: .f2, 0x63: .f3, 0x76: .f4, 0x60: .f5, 0x61: .f6, 0x62: .f7, 0x64: .f8, 0x65: .f9, 0x6D: .f10,
        0x67: .f11, 0x6F: .f12, 0x69: .f13, 0x6B: .f14, 0x71: .f15, 0x6A: .f16, 0x40: .f17, 0x4F: .f18, 0x50: .f19, 0x5A: .f20,
        0x72: .help, 0x73: .home, 0x74: .pageUp, 0x75: .delete, 0x77: .end, 0x79: .pageDown,
        0x7B: .arrowLeft, 0x7C: .arrowRight, 0x7D: .arrowDown, 0x7E: .arrowUp, 0x6E: .contextMenu,
        eisu: .eisu, kana: .kanjiMode
    ]

    /// AppKit 用私用区字符表示的功能键（NSEvent.h 里的 NSUpArrowFunctionKey 等）
    static let functionCharacters: [UInt32: NamedKey] = [
        0xF700: .arrowUp, 0xF701: .arrowDown, 0xF702: .arrowLeft, 0xF703: .arrowRight,
        0xF704: .f1, 0xF705: .f2, 0xF706: .f3, 0xF707: .f4, 0xF708: .f5, 0xF709: .f6, 0xF70A: .f7, 0xF70B: .f8,
        0xF70C: .f9, 0xF70D: .f10, 0xF70E: .f11, 0xF70F: .f12, 0xF710: .f13, 0xF711: .f14, 0xF712: .f15, 0xF713: .f16,
        0xF714: .f17, 0xF715: .f18, 0xF716: .f19, 0xF717: .f20, 0xF718: .f21, 0xF719: .f22, 0xF71A: .f23, 0xF71B: .f24,
        0xF727: .insert, 0xF728: .delete, 0xF729: .home, 0xF72B: .end, 0xF72C: .pageUp, 0xF72D: .pageDown,
        0xF72E: .printScreen, 0xF72F: .scrollLock, 0xF730: .pause, 0xF738: .print, 0xF739: .clear,
        0xF741: .select, 0xF742: .execute, 0xF743: .undo, 0xF744: .redo, 0xF745: .find, 0xF746: .help
    ]
}

/// NSEvent.modifierFlags 的位（NSEvent.h 与 IOKit 的 IOLLEvent.h）。device 开头的分左右。
enum NSEventFlag {
    static let capsLock: UInt = 1 << 16
    static let shift: UInt = 1 << 17
    static let control: UInt = 1 << 18
    static let option: UInt = 1 << 19
    static let command: UInt = 1 << 20
    static let function: UInt = 1 << 23

    static let deviceLeftControl: UInt = 0x0001
    static let deviceLeftShift: UInt = 0x0002
    static let deviceRightShift: UInt = 0x0004
    static let deviceLeftCommand: UInt = 0x0008
    static let deviceRightCommand: UInt = 0x0010
    static let deviceLeftOption: UInt = 0x0020
    static let deviceRightOption: UInt = 0x0040
    static let deviceRightControl: UInt = 0x2000
}
