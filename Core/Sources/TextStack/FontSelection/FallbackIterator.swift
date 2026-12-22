/// 给一段文字依次提供该试的字体（对应 Blink 的 FontFallbackIterator）
struct FallbackIterator {
    private enum Stage { case group, priority, system, firstCandidate, exhausted }

    private let group: FontGroup
    private let priority: FontPriority
    private var stage = Stage.group
    private var index = 0
    private var askedCharacters: Set<UInt32> = []
    private var returned: Set<ObjectIdentifier> = []
    private var firstCandidate: SizedFont?

    init(_ group: FontGroup, priority: FontPriority) {
        self.group = group
        self.priority = priority
    }

    /// 还有别的字体可试；没有时缺字就画成方框
    var hasNext: Bool { stage != .exhausted }

    /// 要不要把缺的字全列出来；否则列到第一个看得出文种的字为止
    var needsAllMissingCharacters: Bool { stage == .group && group.font(at: index)?.typeface.isBundled == true }

    mutating func reset() { self = FallbackIterator(group, priority: priority) }

    /// `missing`：还没有字形的字，系统回退拿它去问
    mutating func next(missing: [UInt32]) -> SizedFont? {
        while true {
            switch stage {
            case .group:
                guard let font = group.font(at: index) else {
                    stage = priority == .text ? .system : .priority
                    continue
                }
                index += 1
                if let font = unique(font) { return font }
            case .priority:
                stage = .system
                let font = group.library.fallback.font(for: missing[0], primary: group.primary, style: group.style, size: group.size, priority: priority)
                if let font = font.flatMap({ unique($0) }) { return font }
            case .system:
                if let font = systemFont(missing) {
                    if let font = unique(font) { return font }
                    continue
                }
                stage = .firstCandidate
                if let font = group.library.lastResort(group.style, group.size).flatMap({ unique($0) }) { return font }
            case .firstCandidate:
                stage = .exhausted
                return firstCandidate
            case .exhausted:
                return nil
            }
        }
    }

    /// 试过的字体面不再试
    private mutating func unique(_ font: SizedFont) -> SizedFont? {
        guard returned.insert(ObjectIdentifier(font.typeface)).inserted else { return nil }
        if firstCandidate == nil { firstCandidate = font }
        return font
    }

    private mutating func systemFont(_ missing: [UInt32]) -> SizedFont? {
        guard let first = missing.first else { return nil }
        // 缺一串字时，用第一个看得出文种的去问，标点问不出好结果
        let character = missing.dropFirst().first(where: CharacterRules.hasLikelyScript) ?? first
        guard character != 0, askedCharacters.insert(character).inserted else { return nil }
        return group.library.fallback.font(for: character, primary: group.primary, style: group.style, size: group.size)
    }
}
