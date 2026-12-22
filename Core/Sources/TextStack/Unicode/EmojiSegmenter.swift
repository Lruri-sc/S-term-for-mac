/// 一段文字优先用文字字形还是彩色表情（对应 Blink 的 FontFallbackPriority）
enum FontPriority: UInt8 {
    case text
    /// 带 U+FE0E，明确要文字样式
    case textWithSelector
    case emoji
    /// 带 U+FE0F，明确要彩色
    case emojiWithSelector

    var hasSelector: Bool { self == .textWithSelector || self == .emojiWithSelector }
}

/// 把文字切成一段段"文字"和"表情"（对应 Blink 的 SymbolsIterator + emoji-segmenter 的语法）
struct EmojiSegmenter {
    private let characters: [UInt32]
    private var position = 0
    private var pending: (end: Int, priority: FontPriority)?

    init(_ characters: [UInt32]) { self.characters = characters }

    /// 下一段的末尾（码位下标）；没有了返回 nil
    mutating func next() -> (end: Int, priority: FontPriority)? {
        guard position < characters.count else { return nil }
        var current = pending ?? token(at: position)
        while current.end < characters.count {
            let following = token(at: current.end)
            guard following.priority == current.priority else {
                pending = following
                position = current.end
                return current
            }
            current.end = following.end
        }
        position = characters.count
        return current
    }

    // MARK: 语法（UTS #51）

    private enum Category {
        case other, emoji, keycapBase, keycap, prohibition, joiner, textSelector, emojiSelector
        case tagBase, tag, tagEnd, modifierBase, modifier, flag, emojiPresentation, textPresentation

        /// 可以单独当表情底字的
        var isBase: Bool {
            switch self {
            case .emoji, .keycapBase, .tagBase, .modifierBase, .emojiPresentation, .textPresentation: return true
            default: return false
            }
        }
    }

    private static let categories = PagedTable<Category>(compute: computeCategory)

    private static func computeCategory(_ character: UInt32) -> Category {
        switch character {
        case 0x23, 0x2A, 0x30...0x39: return .keycapBase
        case 0...0x7F: return .other
        case 0x20E3: return .keycap
        case 0x20E0: return .prohibition
        case 0x200D: return .joiner
        case 0xFE0E: return .textSelector
        case 0xFE0F: return .emojiSelector
        case 0x1F3F4: return .tagBase
        case 0xE0030...0xE0039, 0xE0061...0xE007A: return .tag
        case 0xE007F: return .tagEnd
        default: break
        }
        if ICU.has(UnicodeProperty.emojiModifierBase, character) { return .modifierBase }
        if (0x1F3FB...0x1F3FF).contains(character) { return .modifier }
        if CharacterTraits.isRegionalIndicator(character) { return .flag }
        if ICU.has(UnicodeProperty.emojiPresentation, character) { return .emojiPresentation }
        if ICU.has(UnicodeProperty.emoji, character) { return .textPresentation }
        // 预留给将来的表情码位也按表情算
        let isReserved = CharacterTraits.category(character) == GeneralCategory.unassigned && CharacterTraits.isExtendedPictographic(character)
        return isReserved ? .emoji : .other
    }

    private func category(_ i: Int) -> Category { i < characters.count ? EmojiSegmenter.categories[characters[i]] : .other }

    /// 从 start 起最长的一个记号。落单的肤色、落单的国旗字母、没带 U+FE0F 的键帽都算文字
    private func token(at start: Int) -> (end: Int, priority: FontPriority) {
        let first = category(start), second = category(start + 1)
        if first == .flag && second == .flag { return (start + 2, .emoji) }
        guard first.isBase else { return (start + 1, .text) }
        if first == .keycapBase && category(start + 2) == .keycap {
            if second == .textSelector { return (start + 3, .textWithSelector) }
            if second == .emojiSelector { return (start + 3, .emojiWithSelector) }
        }
        if let end = joinedSequence(from: start) { return (end, .emoji) }
        if first == .tagBase && second == .tag {
            var end = start + 2
            while category(end) == .tag { end += 1 }
            if category(end) == .tagEnd { return (end + 1, .emoji) }
        }
        switch second {
        case .textSelector: return (start + 2, .textWithSelector)
        case .emojiSelector: return (start + 2, .emojiWithSelector)
        case .prohibition: return (start + 2, .emoji)
        case .modifier where first == .modifierBase: return (start + 2, .emoji)
        default: break
        }
        switch first {
        case .emojiPresentation, .tagBase, .modifierBase: return (start + 1, .emoji)
        default: return (start + 1, .text)
        }
    }

    /// 用 ZWJ 连起来的一串；至少两节才算
    private func joinedSequence(from start: Int) -> Int? {
        func element(_ i: Int) -> Int? {
            let kind = category(i)
            guard kind.isBase else { return nil }
            let next = category(i + 1)
            return next == .emojiSelector || kind == .modifierBase && next == .modifier ? i + 2 : i + 1
        }
        guard var end = element(start), category(end) == .joiner else { return nil }
        var result: Int?
        while category(end) == .joiner, let next = element(end + 1) {
            end = next
            result = end
        }
        return result
    }
}
