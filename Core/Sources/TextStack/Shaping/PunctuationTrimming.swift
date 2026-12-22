import CoreGraphics
import CoreText

// 全角标点连用时挤掉多余的半个空白（CSS text-spacing-trim: normal，对应 Blink 的 HanKerning）。
// 只对带 halt 特性的字体生效；挤法是给那个字单独打开 halt。

/// 标点占哪半边；narrow 是本来就不占全角的
enum PunctuationType: UInt8 {
    case other, open, close, middle, openNarrow, closeNarrow

    /// 前一个字右边、自己左边都是空的
    func trimsBefore(after previous: PunctuationType) -> Bool {
        self == .open && (previous == .open || previous == .middle || previous == .close || previous == .openNarrow)
    }

    /// 自己是收尾标点，后面还是标点
    func trimsAfter(before next: PunctuationType) -> Bool { self == .close && (next == .close || next == .middle || next == .closeNarrow) }
}

/// 某款字体里标点各占哪半边：句号、冒号的摆法各国不同，得看墨迹在哪
struct PunctuationShapes {
    private(set) var canTrim = false
    /// 字体自己会处理相邻标点，只剩两端要管
    private(set) var isContextual = false
    private var dot = PunctuationType.other
    private var colon = PunctuationType.other
    private var semicolon = PunctuationType.other
    private var isQuoteFullWidth = false

    init(font: SizedFont, locale: TextLocale) {
        let positioning = font.shaping.program.positioning
        guard positioning.hasFeature(tag("halt")) else { return }
        // 前 4 个是点号，接着冒号、分号，最后 4 个是引号
        let samples: [UInt32] = [0x3001, 0x3002, 0xFF0C, 0xFF0E, 0xFF1A, 0xFF1B, 0x201C, 0x2018, 0x201D, 0x2019]
        let buffer = ShapingBuffer()
        for (i, character) in samples.enumerated() { buffer.append(character, cluster: Int32(i)) }
        let key = ShapePlan.Key(script: locale.hanScript, isRightToLeft: false, languages: locale.openTypeLanguages, features: .none)
        let shaping = font.shaping
        Shaper(buffer: buffer, font: shaping, plan: shaping.program.plan(key, coordinates: shaping.coordinates)) {
            shaping.program.characterMap.variationGlyph($0, selector: $1)
        }.run()
        guard buffer.count == samples.count, samples.indices.allSatisfy({ buffer.info[$0].cluster == $0 }) else { return }

        struct Sample {
            let glyph: UInt32
            let advance: Float
            let ink: GlyphInk.Bounds
            var type: PunctuationType {
                let half = advance / 2
                if ink.right <= half { return .close }
                if ink.left >= half { return .open }
                return ink.width <= half && ink.left >= half / 2 ? .middle : .other
            }
        }
        let glyphs = samples.indices.map { i -> Sample in
            let glyph = buffer.info[i].codepoint, position = buffer.positions[i], shift = Float(position.xOffset) / 65536
            var ink = font.ink.bounds(CGGlyph(truncatingIfNeeded: glyph))
            ink.left += shift
            ink.right += shift
            return Sample(glyph: glyph, advance: Float(position.xAdvance) / 65536, ink: ink)
        }
        /// 一组字宽度、位置都一致才作数，字体里没有的不算
        func common(_ range: Range<Int>) -> PunctuationType {
            let present = glyphs[range].filter { $0.glyph != 0 }
            guard let first = present.first, present.allSatisfy({ $0.advance == first.advance && $0.type == first.type }) else { return .other }
            return first.type
        }
        canTrim = true
        isContextual = positioning.hasFeature(tag("chws"))
        dot = common(0..<4)
        colon = common(4..<5)
        semicolon = common(5..<6)
        isQuoteFullWidth = common(6..<8) == .open && common(8..<10) == .close
    }

    func type(of unit: UInt16) -> PunctuationType {
        switch unit {
        case 0x3001, 0x3002, 0xFF0C, 0xFF0E: return dot
        case 0xFF1A: return colon
        case 0xFF1B: return semicolon
        case 0x2018, 0x201C: return isQuoteFullWidth ? .open : .openNarrow
        case 0x2019, 0x201D: return isQuoteFullWidth ? .close : .closeNarrow
        case 0x3000, 0x00B7, 0x2027, 0x30FB: return .middle
        default: return PunctuationShapes.types[UInt32(unit)]
        }
    }

    private static let types = PagedTable<PunctuationType> { character in
        let category = CharacterTraits.category(character)
        guard category == GeneralCategory.openPunctuation || category == GeneralCategory.closePunctuation else { return .other }
        let isOpen = category == GeneralCategory.openPunctuation
        let isFullWidth = (0x3000...0x303F).contains(character) || ICU.property(character, UnicodeProperty.eastAsianWidth) == 3
        return isFullWidth ? isOpen ? .open : .close : isOpen ? .openNarrow : .closeNarrow
    }

    /// 粗筛：可能涉及挤压的字
    static func mayTrim(_ unit: UInt16) -> Bool { (0x2018...0x301F).contains(unit) || (0xFF08...0xFF60).contains(unit) }
}

/// 一段文字的挤压过程。前一款字体缺的字换后一款字体补时，标点的类型要跟着当初那款字体走，所以得记着。
struct PunctuationTrimmer {
    struct Edges {
        var isLineStart = false
        var trimsEnd = false
    }

    private let text: [UInt16]
    private var knownTypes: [Int: PunctuationType] = [:]
    private var lastRange: Range<Int>?
    private var lastShapes: PunctuationShapes?

    /// 要挤成半角的字
    private(set) var trimmed: [Int] = []
    /// 挤压让这些位置前面不能随便断开
    private(set) var unsafe: [Int] = []

    init(_ text: [UInt16]) { self.text = text }

    /// 返回 false：这款字体不参与
    mutating func apply(_ range: Range<Int>, shapes: PunctuationShapes, edges: Edges) -> Bool {
        trimmed.removeAll(keepingCapacity: true)
        unsafe.removeAll(keepingCapacity: true)
        guard shapes.canTrim else { return false }
        let start = range.lowerBound, end = range.upperBound
        var usedStart = start, usedEnd = end

        var last: PunctuationType
        if start > 0 && !edges.isLineStart {
            usedStart = start - 1
            last = type(start - 1, shapes, prefersKnown: true)
            let first = type(start, shapes)
            if first.trimsBefore(after: last) {
                trimmed.append(start)
                unsafe.append(start)
            }
            last = first
        } else {
            last = type(start, shapes)
        }

        if shapes.isContextual {
            if end - 1 > start { last = shapes.type(of: text[end - 1]) }
        } else {
            for i in range.dropFirst() {
                let next = type(i, shapes)
                if last.trimsAfter(before: next) {
                    trimmed.append(i - 1)
                    unsafe.append(i)
                } else if next.trimsBefore(after: last) {
                    trimmed.append(i)
                    unsafe.append(i)
                }
                last = next
            }
        }
        if edges.trimsEnd {
            trimmed.append(end - 1)
        } else if end < text.count {
            usedEnd = end + 1
            let next = shapes.isContextual ? shapes.type(of: text[end]) : type(end, shapes, prefersKnown: true)
            if last.trimsAfter(before: next) { trimmed.append(end - 1) }
        }
        lastRange = usedStart..<usedEnd
        lastShapes = shapes
        return true
    }

    /// 还有字要换字体：把这款字体对标点的看法记下来
    mutating func rememberTypes() {
        guard let lastRange, let lastShapes else { return }
        let isFirst = knownTypes.isEmpty
        for i in lastRange {
            let isEdge = i == lastRange.lowerBound || i == lastRange.upperBound - 1
            if isFirst || !isEdge || knownTypes[i] == nil { knownTypes[i] = lastShapes.type(of: text[i]) }
        }
    }

    private mutating func type(_ index: Int, _ shapes: PunctuationShapes, prefersKnown: Bool = false) -> PunctuationType {
        guard !knownTypes.isEmpty else { return shapes.type(of: text[index]) }
        if prefersKnown, let known = knownTypes[index] { return known }
        let type = shapes.type(of: text[index])
        knownTypes[index] = type
        return type
    }
}
