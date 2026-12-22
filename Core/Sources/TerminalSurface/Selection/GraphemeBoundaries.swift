import CICU

/// 字素边界：左右方向键一次走几个码元，退格一次删几个。规则照 Blink 的 state_machines。
struct GraphemeBoundaries {
    private let text: [UInt16]

    init(_ text: [UInt16]) { self.text = text }

    /// 往右走一个字
    func next(after offset: Int) -> Int { scan { ubrk_following($0, Int32(offset)) } ?? text.count }

    /// 往左走一个字
    func previous(before offset: Int) -> Int { scan { ubrk_preceding($0, Int32(offset)) } ?? 0 }

    private func scan(_ find: (OpaquePointer) -> Int32) -> Int? {
        text.withUnsafeBufferPointer { buffer in
            var status: Int32 = 0
            guard let iterator = ubrk_open(Int32(UBRK_CHARACTER), "en", buffer.baseAddress, Int32(buffer.count), &status) else { return nil }
            defer { ubrk_close(iterator) }
            let found = find(iterator)
            return Int(found) == UBRK_DONE ? nil : Int(found)
        }
    }

    // MARK: 退格

    /// 退格删到哪：表情（带肤色、性别、家庭、国旗、按键帽）整个删掉，其余一次只删一个码点，
    /// 所以带几个声调的字母要按几次
    func backspaceTarget(before offset: Int) -> Int {
        var cursor = offset
        guard let last = takeCodePoint(before: &cursor) else { return 0 }
        if last == 0x0A { return peek(cursor) == 0x0D ? cursor - 1 : cursor }
        if Self.isRegionalIndicator(last) { return flagStart(before: cursor) }
        if last == 0x20E3 { return keycapStart(before: cursor) }
        if last == 0xE007F { return tagSequenceStart(before: cursor) }
        if Self.isVariationSelector(last) {
            let withoutSelector = cursor
            guard let base = takeCodePoint(before: &cursor) else { return withoutSelector }
            if Self.isPictographic(base) { return joinedEmojiStart(before: cursor) }
            return !Self.isVariationSelector(base) && Self.combiningClass(base) == 0 ? cursor : withoutSelector
        }
        if Self.isSkinTone(last) { return skinToneStart(before: cursor) }
        return Self.isPictographic(last) ? joinedEmojiStart(before: cursor) : cursor
    }

    /// 一对国旗字母是一面旗：前面连着奇数个时，和紧挨着的那个成对
    private func flagStart(before offset: Int) -> Int {
        var (cursor, count, start) = (offset, 0, offset)
        while let previous = takeCodePoint(before: &cursor), Self.isRegionalIndicator(previous) {
            count += 1
            if count == 1 { start = cursor }
        }
        return count % 2 == 1 ? start : offset
    }

    private func keycapStart(before offset: Int) -> Int {
        var cursor = offset
        guard var base = takeCodePoint(before: &cursor) else { return offset }
        if Self.isVariationSelector(base) {
            guard let previous = takeCodePoint(before: &cursor) else { return offset }
            base = previous
        }
        return (0x30...0x39).contains(base) || base == 0x23 || base == 0x2A ? cursor : offset
    }

    private func skinToneStart(before offset: Int) -> Int {
        var cursor = offset
        guard var base = takeCodePoint(before: &cursor) else { return offset }
        let hasSelector = Self.isVariationSelector(base)
        if hasSelector {
            guard let previous = takeCodePoint(before: &cursor) else { return offset }
            base = previous
        }
        guard u_hasBinaryProperty(Int32(base), Self.emojiModifierBase) != 0 else { return offset }
        return hasSelector ? cursor : joinedEmojiStart(before: cursor)
    }

    /// 用零宽连字符连起来的一串表情（家庭、职业）算一个
    private func joinedEmojiStart(before offset: Int) -> Int {
        var start = offset
        while true {
            var cursor = start
            guard takeCodePoint(before: &cursor) == 0x200D, var base = takeCodePoint(before: &cursor) else { return start }
            if Self.isVariationSelector(base) {
                guard let previous = takeCodePoint(before: &cursor) else { return start }
                base = previous
            }
            guard Self.isPictographic(base) || Self.isSkinTone(base) else { return start }
            if Self.isSkinTone(base) { return skinToneStart(before: cursor) }
            start = cursor
        }
    }

    /// 英格兰、苏格兰的旗：黑旗后面跟着一串看不见的标签字符
    private func tagSequenceStart(before offset: Int) -> Int {
        var cursor = offset
        var sawTag = false
        while let previous = takeCodePoint(before: &cursor) {
            if (0xE0020...0xE007E).contains(previous) { sawTag = true; continue }
            guard sawTag, Self.isPictographic(previous) else { return offset }
            return cursor
        }
        return offset
    }

    // MARK: 取码点

    private func peek(_ end: Int) -> UInt16? { end > 0 ? text[end - 1] : nil }

    private func takeCodePoint(before cursor: inout Int) -> UInt32? {
        guard cursor > 0 else { return nil }
        let unit = text[cursor - 1]
        if UTF16.isTrailSurrogate(unit), cursor > 1, UTF16.isLeadSurrogate(text[cursor - 2]) {
            let lead = text[cursor - 2]
            cursor -= 2
            return 0x10000 + ((UInt32(lead) - 0xD800) << 10) + (UInt32(unit) - 0xDC00)
        }
        cursor -= 1
        return UInt32(unit)
    }

    // 属性编号见 ICU 的 uchar.h：UCHAR_VARIATION_SELECTOR、UCHAR_EMOJI_MODIFIER_BASE、UCHAR_EXTENDED_PICTOGRAPHIC、UCHAR_CANONICAL_COMBINING_CLASS
    private static let variationSelector: Int32 = 36, emojiModifierBase: Int32 = 60, extendedPictographic: Int32 = 64
    private static func combiningClass(_ c: UInt32) -> Int32 { u_getIntPropertyValue(Int32(c), 0x1002) }
    private static func isRegionalIndicator(_ c: UInt32) -> Bool { (0x1F1E6...0x1F1FF).contains(c) }
    private static func isSkinTone(_ c: UInt32) -> Bool { (0x1F3FB...0x1F3FF).contains(c) }
    private static func isVariationSelector(_ c: UInt32) -> Bool { u_hasBinaryProperty(Int32(c), variationSelector) != 0 }
    private static func isPictographic(_ c: UInt32) -> Bool { u_hasBinaryProperty(Int32(c), extendedPictographic) != 0 }
}
