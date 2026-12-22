/// 网页里 KeyboardEvent 上和输入有关的几个字段。原版的按键处理全部以它为准。
public struct DOMKeyEvent: Equatable {
    public enum Phase { case down, up }

    public var phase: Phase
    /// 按出来的是什么（随键盘布局变）
    public var key: DOMKey
    /// 按的是哪个物理键（不随布局变）："KeyA"、"Digit1"、"ArrowUp"……不认识的键是空串
    public var code: String
    public var modifiers: KeyModifiers
    public var isRepeat: Bool

    public init(phase: Phase = .down, key: DOMKey, code: String, modifiers: KeyModifiers = [], isRepeat: Bool = false) {
        self.phase = phase
        self.key = key
        self.code = code
        self.modifiers = modifiers
        self.isRepeat = isRepeat
    }
}

/// 键盘和鼠标事件带的修饰键。option / command 就是 DOM 的 altKey / metaKey。
public struct KeyModifiers: OptionSet, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let shift = KeyModifiers(rawValue: 1)
    public static let option = KeyModifiers(rawValue: 2)
    public static let control = KeyModifiers(rawValue: 4)
    public static let command = KeyModifiers(rawValue: 8)

    /// 从 NSEvent.modifierFlags.rawValue 取
    public init(nsEventFlags flags: UInt) {
        self = []
        if flags & NSEventFlag.shift != 0 { insert(.shift) }
        if flags & NSEventFlag.option != 0 { insert(.option) }
        if flags & NSEventFlag.control != 0 { insert(.control) }
        if flags & NSEventFlag.command != 0 { insert(.command) }
    }
}

/// KeyboardEvent.key。原版里它是字符串，这里分成"字符"和"有名字的键"，免得拿 Swift 字符串按
/// 规范等价去比（开尔文符号 K 会等于字母 K）。
public enum DOMKey: Hashable {
    case character(Unicode.Scalar)
    case named(NamedKey)
    /// 死键（法语的 ^、美式布局的 Option+E）：要等下一个键才知道是什么字符
    case dead
    case unidentified

    /// DOM 里的那个字符串
    public var string: String {
        switch self {
        case .character(let scalar): return String(scalar)
        case .named(let key): return key.rawValue
        case .dead: return "Dead"
        case .unidentified: return "Unidentified"
        }
    }
}

/// Chromium 在 mac 上可能给出的全部键名，rawValue 就是 DOM 里的字符串
public enum NamedKey: String, CaseIterable {
    case enter = "Enter", tab = "Tab", backspace = "Backspace", escape = "Escape"
    case shift = "Shift", control = "Control", alt = "Alt", meta = "Meta", capsLock = "CapsLock", fn = "Fn"
    case arrowUp = "ArrowUp", arrowDown = "ArrowDown", arrowLeft = "ArrowLeft", arrowRight = "ArrowRight"
    case home = "Home", end = "End", pageUp = "PageUp", pageDown = "PageDown", insert = "Insert", delete = "Delete"
    case f1 = "F1", f2 = "F2", f3 = "F3", f4 = "F4", f5 = "F5", f6 = "F6", f7 = "F7", f8 = "F8", f9 = "F9", f10 = "F10", f11 = "F11", f12 = "F12"
    case f13 = "F13", f14 = "F14", f15 = "F15", f16 = "F16", f17 = "F17", f18 = "F18", f19 = "F19", f20 = "F20", f21 = "F21", f22 = "F22", f23 = "F23", f24 = "F24"
    case help = "Help", contextMenu = "ContextMenu", clear = "Clear", printScreen = "PrintScreen", scrollLock = "ScrollLock", pause = "Pause"
    case print = "Print", select = "Select", execute = "Execute", undo = "Undo", redo = "Redo", find = "Find"
    case audioVolumeUp = "AudioVolumeUp", audioVolumeDown = "AudioVolumeDown", audioVolumeMute = "AudioVolumeMute"
    case eisu = "Eisu", kanjiMode = "KanjiMode"
}
