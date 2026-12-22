import Foundation

/// 一个 NSEvent 里和键盘映射有关的裸字段。Chromium 不看 charactersIgnoringModifiers 就能定出 key / code，所以这里没有它。
public struct NativeKeyEvent: Equatable {
    public enum Kind { case keyDown, keyUp, flagsChanged }

    public var kind: Kind
    public var keyCode: UInt16
    /// NSEvent.characters；flagsChanged 没有，留空
    public var characters: [UInt16]
    /// NSEvent.modifierFlags.rawValue 原样传，连设备位一起（分左右修饰键、判断有没有别的修饰键都要用）
    public var modifierFlags: UInt
    public var isRepeat: Bool

    public init(kind: Kind, keyCode: UInt16, characters: [UInt16] = [], modifierFlags: UInt, isRepeat: Bool = false) {
        self.kind = kind
        self.keyCode = keyCode
        self.characters = characters
        self.modifierFlags = modifierFlags
        self.isRepeat = isRepeat
    }
}

extension DOMKeyEvent {
    /// 按 Chromium 152 在 mac 上的规则把 NSEvent 换成网页看到的键盘事件。nil = 浏览器自己就忽略了，页面收不到。
    public init?(_ event: NativeKeyEvent, layout: KeyboardLayout) {
        // 只按 Fn、以及 JIS PC 键盘上几个不认识的键，浏览器不往下传
        if event.kind == .flagsChanged, [0, 10, 63, 255].contains(event.keyCode) { return nil }
        self.init(
            phase: event.isKeyUp ? .up : .down,
            key: event.kind == .flagsChanged ? Self.positionalKey(event.keyCode) : Self.key(of: event, layout: layout),
            code: KeyCodeTable.codes[event.keyCode] ?? "",
            modifiers: KeyModifiers(nsEventFlags: event.modifierFlags),
            isRepeat: event.kind != .flagsChanged && event.isRepeat
        )
    }

    /// DomKeyFromNSEvent
    private static func key(of event: NativeKeyEvent, layout: KeyboardLayout) -> DOMKey {
        // JIS 键盘的英数 / かな键带着一个空格字符，其实只是切输入法
        if event.keyCode == KeyCodeTable.eisu || event.keyCode == KeyCodeTable.kana { return positionalKey(event.keyCode) }

        let translation = layout.translate(keyCode: event.keyCode, modifiers: GlyphModifiers(nsEventFlags: event.modifierFlags))
        guard case .character(let layoutCharacter) = translation else { return .dead }

        if let scalar = lastScalar(of: event.characters), isPrintable(scalar) { return key(for: scalar) }

        // Ctrl 组合给的是控制字符：换成"不按 Ctrl 时这个键会打出来的字符"
        if event.modifierFlags & ~GlyphModifiers.nsEventMask != 0,
           let scalar = Unicode.Scalar(layoutCharacter), isPrintable(scalar) { return key(for: scalar) }

        return positionalKey(event.keyCode)
    }

    private static func key(for scalar: Unicode.Scalar) -> DOMKey {
        if let named = KeyCodeTable.functionCharacters[scalar.value] { return .named(named) }
        return .character(scalar)
    }

    private static func positionalKey(_ keyCode: UInt16) -> DOMKey {
        KeyCodeTable.namedKeys[keyCode].map(DOMKey.named) ?? .unidentified
    }

    private static func isPrintable(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value > 0x1F && !(0x7F...0x9F).contains(scalar.value)
    }

    /// 合成（NFC）之后的最后一个字符。上一个死键和这个键凑不成一个字符时，characters 里两个都有，前一个是
    /// 死键留下的，所以取最后一个。末尾是孤立的代理项时返回 nil。
    private static func lastScalar(of characters: [UInt16]) -> Unicode.Scalar? {
        guard let last = characters.last else { return nil }
        let isPaired = UTF16.isTrailSurrogate(last) && characters.dropLast().last.map(UTF16.isLeadSurrogate) == true
        guard isPaired || Unicode.Scalar(last) != nil else { return nil }
        return String(decoding: characters, as: UTF16.self).precomposedStringWithCanonicalMapping.unicodeScalars.last
    }
}

extension NativeKeyEvent {
    fileprivate var isKeyUp: Bool {
        guard kind == .flagsChanged else { return kind == .keyUp }
        typealias Flag = NSEventFlag
        switch keyCode {
        case 0x37: return isModifierUp(Flag.command, this: Flag.deviceLeftCommand, other: Flag.deviceRightCommand)
        case 0x36: return isModifierUp(Flag.command, this: Flag.deviceRightCommand, other: Flag.deviceLeftCommand)
        case 0x38: return isModifierUp(Flag.shift, this: Flag.deviceLeftShift, other: Flag.deviceRightShift)
        case 0x3C: return isModifierUp(Flag.shift, this: Flag.deviceRightShift, other: Flag.deviceLeftShift)
        case 0x3A: return isModifierUp(Flag.option, this: Flag.deviceLeftOption, other: Flag.deviceRightOption)
        case 0x3D: return isModifierUp(Flag.option, this: Flag.deviceRightOption, other: Flag.deviceLeftOption)
        case 0x3B: return isModifierUp(Flag.control, this: Flag.deviceLeftControl, other: Flag.deviceRightControl)
        case 0x3E: return isModifierUp(Flag.control, this: Flag.deviceRightControl, other: Flag.deviceLeftControl)
        case 0x39: return modifierFlags & Flag.capsLock == 0
        default: return false
        }
    }

    /// 系统有一个不分左右的正式标志，和两个分左右的设备位。两边说法一致才信设备位，否则信正式标志。
    private func isModifierUp(_ either: UInt, this: UInt, other: UInt) -> Bool {
        let eitherDown = modifierFlags & either != 0
        let thisDown = modifierFlags & this != 0
        let otherDown = modifierFlags & other != 0
        return eitherDown == (thisDown || otherDown) ? !thisDown : !eitherDown
    }
}
