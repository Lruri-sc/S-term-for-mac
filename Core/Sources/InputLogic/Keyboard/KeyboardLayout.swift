import Carbon

/// 键盘布局：物理键加上会改变字形的修饰键 → 字符
public protocol KeyboardLayout {
    func translate(keyCode: UInt16, modifiers: GlyphModifiers) -> LayoutTranslation
}

/// 会让同一个键打出不同字符的修饰键（Ctrl 和 Cmd 不算）
public struct GlyphModifiers: OptionSet, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let shift = GlyphModifiers(rawValue: 1)
    public static let capsLock = GlyphModifiers(rawValue: 2)
    public static let option = GlyphModifiers(rawValue: 4)

    static let nsEventMask = NSEventFlag.shift | NSEventFlag.capsLock | NSEventFlag.option

    public init(nsEventFlags flags: UInt) {
        self = []
        if flags & NSEventFlag.shift != 0 { insert(.shift) }
        if flags & NSEventFlag.capsLock != 0 { insert(.capsLock) }
        if flags & NSEventFlag.option != 0 { insert(.option) }
    }
}

public enum LayoutTranslation: Equatable {
    /// 打出来的第一个 UTF-16 码元；0 表示这个键打不出字符
    case character(UInt16)
    case deadKey
}

/// 系统当前选中的键盘布局。底层的 TIS 接口只能在主线程用。
public struct SystemKeyboardLayout: KeyboardLayout {
    public init() {}

    public func translate(keyCode: UInt16, modifiers: GlyphModifiers) -> LayoutTranslation {
        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return .character(0xFFFD)             // 没有 Unicode 布局数据的老布局，Chromium 就是这么给的
        }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        return Self.translate(layoutData: data, keyboardType: LMGetKbdLast(), keyCode: keyCode, modifiers: modifiers)
    }

    /// keyboardType 是最近敲的那块键盘的硬件类型：有些布局在美式、欧式、日式键盘上有几个键的字符不一样
    static func translate(layoutData: CFData, keyboardType: UInt8, keyCode: UInt16, modifiers: GlyphModifiers) -> LayoutTranslation {
        guard let bytes = CFDataGetBytePtr(layoutData) else { return .character(0xFFFD) }
        var state = 0
        if modifiers.contains(.shift) { state |= shiftKey }
        if modifiers.contains(.capsLock) { state |= alphaLock }
        if modifiers.contains(.option) { state |= optionKey }
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        // 选项给 0：死键要照常生效，这样才认得出它是死键
        UCKeyTranslate(layout, keyCode, UInt16(kUCKeyActionDown), UInt32(state >> 8), UInt32(keyboardType), 0,
                       &deadKeyState, characters.count, &length, &characters)
        return deadKeyState == 0 ? .character(characters[0]) : .deadKey
    }
}
