/// 整形前的规范化：按"字体里有什么"决定把字拆开还是合起来（对应 hb-ot-shape-normalize）。
/// 顺便给每个字符查好字形，写进 `GlyphInfo.glyph`。
struct Normalizer {
    let buffer: ShapingBuffer
    let font: ShapingFont
    let plan: ShapePlan
    /// "字 + 变体选择符"对应的字形；nil 表示当成两个字符分开处理
    let variationGlyph: (UInt32, UInt32) -> UInt32?

    private static let maximumMarksToSort = 32

    /// 返回有没有空格是借 U+0020 的字形顶替的（宽度要另算）
    func run() -> Bool {
        guard buffer.count > 0 else { return false }
        var usesFallbackSpaces = false
        let hasMarks = decompose(&usesFallbackSpaces)
        if hasMarks { reorder() }
        unhideInertJoiners()
        if hasMarks && plan.shaper.normalizes { recompose() }
        return usesFallbackSpaces
    }

    private func next(_ glyph: UInt32) {
        buffer.current.glyph = glyph
        buffer.nextGlyph()
    }

    private func output(_ character: UInt32, _ glyph: UInt32) {
        buffer.current.glyph = glyph
        buffer.outputGlyph(character)
        buffer.out[buffer.outCount - 1].unicodeProperties = CharacterTraits.properties(character)
    }

    // MARK: 拆

    private func decompose(_ usesFallbackSpaces: inout Bool) -> Bool {
        buffer.clearOutput()
        let count = buffer.count
        var hasMarks = false
        while buffer.index < count {
            var end = buffer.index + 1
            while end < count, !buffer.info[end].isUnicodeMark { end += 1 }
            // 最后一个字留给后面的记号
            if end < count { end -= 1 }
            while buffer.index < end { decomposeCurrent(keepsWholeIfPossible: true, &usesFallbackSpaces) }
            if buffer.index == count { break }
            hasMarks = true
            end = buffer.index + 1
            while end < count, buffer.info[end].isUnicodeMark { end += 1 }
            if (buffer.index..<end).contains(where: { CharacterTraits.isVariationSelector(buffer.info[$0].codepoint) }) {
                passThroughVariations(until: end)
            } else {
                while buffer.index < end { decomposeCurrent(keepsWholeIfPossible: !plan.shaper.normalizes, &usesFallbackSpaces) }
            }
        }
        buffer.sync()
        return hasMarks
    }

    /// 返回拆出来几个字符；0 = 没拆成（没有分解，或字体缺其中的部件）
    private func decompose(_ character: UInt32, keepsWholeIfPossible: Bool) -> Int {
        guard let (first, second) = ICU.decompose(character) else { return 0 }
        let secondGlyph = second == 0 ? 0 : font.glyph(second)
        if second != 0 && secondGlyph == 0 { return 0 }
        let firstGlyph = font.glyph(first)
        func outputBoth() -> Int {
            output(first, firstGlyph)
            guard second != 0 else { return 1 }
            output(second, secondGlyph)
            return 2
        }
        if keepsWholeIfPossible && firstGlyph != 0 { return outputBoth() }
        let deeper = decompose(first, keepsWholeIfPossible: keepsWholeIfPossible)
        if deeper > 0 {
            guard second != 0 else { return deeper }
            output(second, secondGlyph)
            return deeper + 1
        }
        return firstGlyph != 0 ? outputBoth() : 0
    }

    private func decomposeCurrent(keepsWholeIfPossible: Bool, _ usesFallbackSpaces: inout Bool) {
        let character = buffer.current.codepoint
        let glyph = font.glyph(character)
        if keepsWholeIfPossible && glyph != 0 { return next(glyph) }
        if decompose(character, keepsWholeIfPossible: keepsWholeIfPossible) > 0 { return buffer.skipGlyph() }
        if glyph != 0 { return next(glyph) }
        if buffer.current.category == GeneralCategory.spaceSeparator, let kind = SpaceFallback.kind(of: character) {
            let space = font.glyph(0x20)
            if space != 0 {
                buffer.current.unicodeProperties = buffer.current.unicodeProperties & 0xFF | UInt16(kind.rawValue) << 8
                usesFallbackSpaces = true
                return next(space)
            }
        }
        if character == 0x2011 {
            let hyphen = font.glyph(0x2010)
            if hyphen != 0 { return next(hyphen) }
        }
        next(0)
    }

    /// 簇里有变体选择符就不规范化了
    private func passThroughVariations(until end: Int) {
        func nextNominal() { next(font.glyph(buffer.current.codepoint)) }
        while buffer.index < end - 1 {
            let selector = buffer.info[buffer.index + 1].codepoint
            guard CharacterTraits.isVariationSelector(selector) else {
                nextNominal()
                continue
            }
            let character = buffer.current.codepoint
            if let glyph = variationGlyph(character, selector) {
                buffer.current.glyph = glyph
                buffer.replaceGlyphs(2, with: [character])
            } else {
                nextNominal()
                buffer.current.category = GeneralCategory.format
                buffer.current.unicodeProperties |= UnicodeBits.variationSelector
                nextNominal()
            }
            while buffer.index < end, CharacterTraits.isVariationSelector(buffer.current.codepoint) { nextNominal() }
        }
        if buffer.index < end { nextNominal() }
    }

    // MARK: 排

    private func reorder() {
        var i = 0
        while i < buffer.count {
            guard buffer.info[i].combiningClass != 0 else {
                i += 1
                continue
            }
            var end = i + 1
            while end < buffer.count, buffer.info[end].combiningClass != 0 { end += 1 }
            if end - i <= Normalizer.maximumMarksToSort {
                buffer.sortByCombiningClass(i, end)
                plan.shaper.reorderMarks(buffer, i, end)
            }
            // 和 HarfBuzz 一样多跳一个：end 处的字符组合类必为 0
            i = end + 1
        }
    }

    /// U+034F 只有真的挡住了重排才有意义，否则可以和其他隐形字符一样跳过
    private func unhideInertJoiners() {
        guard buffer.count > 2 else { return }
        for i in 1..<(buffer.count - 1) where buffer.info[i].codepoint == 0x034F {
            let next = buffer.info[i + 1].combiningClass
            if next == 0 || buffer.info[i - 1].combiningClass <= next { buffer.info[i].unicodeProperties &= ~UnicodeBits.hidden }
        }
    }

    // MARK: 合

    private func recompose() {
        buffer.clearOutput()
        let count = buffer.count
        var starter = 0
        buffer.nextGlyph()
        while buffer.index < count {
            if buffer.current.isUnicodeMark {
                let isAdjacent = starter == buffer.outCount - 1 || buffer.out[buffer.outCount - 1].combiningClass < buffer.current.combiningClass
                if isAdjacent, let composed = plan.shaper.compose(buffer.out[starter].codepoint, buffer.current.codepoint, plan: plan) {
                    let glyph = font.glyph(composed)
                    if glyph != 0 {
                        buffer.nextGlyph()
                        buffer.mergeOutClusters(starter, buffer.outCount)
                        buffer.outCount -= 1
                        buffer.out[starter].codepoint = composed
                        buffer.out[starter].glyph = glyph
                        buffer.out[starter].unicodeProperties = CharacterTraits.properties(composed)
                        continue
                    }
                }
            }
            buffer.nextGlyph()
            if buffer.out[buffer.outCount - 1].combiningClass == 0 { starter = buffer.outCount - 1 }
        }
        buffer.sync()
    }
}

/// 字体没有某种空格时，用普通空格的字形加上按定义算的宽度
enum SpaceFallback: UInt8 {
    case standard = 1, em, em2, em3, em4, em5, em6, em16, fourEm18, figure, punctuation, narrow

    static func kind(of character: UInt32) -> SpaceFallback? {
        switch character {
        case 0x0020, 0x00A0: return .standard
        case 0x2001, 0x2003, 0x3000: return .em
        case 0x2000, 0x2002: return .em2
        case 0x2004: return .em3
        case 0x2005: return .em4
        case 0x2009: return .em5
        case 0x2006: return .em6
        case 0x200A: return .em16
        case 0x205F: return .fourEm18
        case 0x2007: return .figure
        case 0x2008: return .punctuation
        case 0x202F: return .narrow
        default: return nil
        }
    }

    /// `natural`：普通空格字形本来的前进量
    func advance(_ font: ShapingFont, natural: Int32) -> Int32 {
        func fraction(_ n: Int32) -> Int32 { (font.scale + n / 2) / n }
        func firstAvailable(_ characters: [UInt32]) -> Int32 {
            for character in characters {
                let glyph = font.glyph(character)
                if glyph != 0 { return font.advance(glyph) }
            }
            return natural
        }
        switch self {
        case .standard: return natural
        case .em: return fraction(1)
        case .em2: return fraction(2)
        case .em3: return fraction(3)
        case .em4: return fraction(4)
        case .em5: return fraction(5)
        case .em6: return fraction(6)
        case .em16: return fraction(16)
        case .fourEm18: return Int32(Int64(font.scale) * 4 / 18)
        case .figure: return firstAvailable(Array(0x30...0x39))
        case .punctuation: return firstAvailable([0x2E, 0x2C])
        case .narrow: return natural / 2
        }
    }
}
