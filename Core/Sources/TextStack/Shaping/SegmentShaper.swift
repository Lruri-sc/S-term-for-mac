import CoreGraphics

/// 给文种、呈现方式都相同的一段文字整形：挨个字体试，缺字的部分留给下一款（对应 HarfBuzzShaper::ShapeSegment）
struct SegmentShaper {
    private enum Step {
        case nextFont
        /// 这个"字 + 变体选择符"哪款字体都没有：不管选择符，从第一款字体重来
        case restart
        case shape(Range<Int>)
    }

    /// 变体选择符（U+FE0F 等）怎么对待
    private enum SelectorHandling {
        case honored
        /// 碰到过字体有这个字、但样式不对的情况
        case unmatched
        case ignored
    }

    let text: [UInt16]
    /// 这次要整形的整个范围；`segment` 已经裁到它里面
    let range: Range<Int>
    let segment: TextSegment
    let isRightToLeft: Bool
    let disablesLigatures: Bool
    let edges: PunctuationTrimmer.Edges
    let languages: [UInt32]
    let buffer: ShapingBuffer

    private var iterator: FallbackIterator
    private var queue: [Step]
    /// `queue` 里下一步的下标
    private var next = 0
    private var hasQueuedNextFont = false
    private var isLastFont = false
    private var selectors = SelectorHandling.honored
    /// 没有后路了，缺的字也照样画（方框）
    private var isFinal: Bool { isLastFont && selectors != .unmatched }

    init(text: [UInt16], range: Range<Int>, segment: TextSegment, group: FontGroup, options: TextShaper.Options, languages: [UInt32], buffer: ShapingBuffer) {
        self.text = text
        self.range = range
        self.segment = segment
        isRightToLeft = options.isRightToLeft
        disablesLigatures = options.letterSpacing != 0
        edges = options.edges
        self.languages = languages
        self.buffer = buffer
        iterator = FallbackIterator(group, priority: segment.priority)
        queue = [.nextFont, .shape(segment.start..<segment.end)]
    }

    mutating func run(into result: inout ShapeResult) {
        var trimmer = text[segment.start..<segment.end].contains(where: PunctuationShapes.mayTrim) ? PunctuationTrimmer(text) : nil
        var font: SizedFont?
        while next < queue.count {
            let step = queue[next]
            next += 1
            guard case let .shape(piece) = step else {
                if case .restart = step {
                    iterator.reset()
                    isLastFont = false
                    selectors = .ignored
                }
                guard next < queue.count, case .shape = queue[next] else { return }
                let missing = missingCharacters(all: iterator.needsAllMissingCharacters)
                font = iterator.next(missing: missing)
                guard font != nil else { return }
                hasQueuedNextFont = false
                continue
            }
            guard let font else { return }
            if !iterator.hasNext { isLastFont = true }
            let trims = trim(piece, font, &trimmer)
            shape(piece, font, trimmed: trims ? trimmer?.trimmed ?? [] : [])
            extract(piece, font, into: &result)
            if trims, let unsafe = trimmer?.unsafe { result.markUnsafeToBreak(unsafe) }
            if trims, next < queue.count { trimmer?.rememberTypes() }
        }
    }

    // MARK: 准备

    /// 等着下一款字体的那些字；不需要全部时，到第一个看得出文种的字为止
    private func missingCharacters(all: Bool) -> [UInt32] {
        var characters: [UInt32] = []
        for step in queue[next...] {
            switch step {
            case .nextFont: return characters
            case .restart: continue
            case let .shape(piece):
                var i = piece.lowerBound
                while i < piece.upperBound {
                    let character = text.codePoint(at: i)
                    i += character > 0xFFFF ? 2 : 1
                    characters.append(ShapingBuffer.replacingSurrogate(character))
                    if !all && !CharacterRules.isCommonOrInherited(character) { return characters }
                }
            }
        }
        return characters
    }

    private func trim(_ piece: Range<Int>, _ font: SizedFont, _ trimmer: inout PunctuationTrimmer?) -> Bool {
        guard trimmer != nil else { return false }
        if piece != segment.start..<segment.end && !text[piece].contains(where: PunctuationShapes.mayTrim) { return false }
        let isAtStart = piece.lowerBound == range.lowerBound, isAtEnd = piece.upperBound == range.upperBound
        let here = PunctuationTrimmer.Edges(isLineStart: edges.isLineStart && isAtStart, trimsEnd: edges.trimsEnd && isAtEnd)
        return trimmer!.apply(piece, shapes: font.punctuation, edges: here)
    }

    private func shape(_ piece: Range<Int>, _ font: SizedFont, trimmed: [Int]) {
        let shaping = font.shaping
        let key = ShapePlan.Key(script: ICU.scriptTag(segment.script), isRightToLeft: isRightToLeft, languages: languages,
                                features: .text(disablesLigatures: disablesLigatures, trimsPunctuation: !trimmed.isEmpty))
        let plan = shaping.program.plan(key, coordinates: shaping.coordinates)
        if plan.isTrivial && !isRightToLeft && buffer.fillPlainly(text, piece, font: shaping) { return }

        buffer.fill(text, piece, isRightToLeft: isRightToLeft)
        let halfWidth = trimmed.map { Int32($0)..<Int32($0 + 1) }
        Shaper(buffer: buffer, font: shaping, plan: plan, variationGlyph: variationGlyph(in: shaping), halfWidthClusters: halfWidth).run()
    }

    /// 比任何字形号都大：字体有这个字，但不是要的样式
    private static let unmatchedGlyph: UInt32 = 0x10000

    private func variationGlyph(in font: ShapingFont) -> (UInt32, UInt32) -> UInt32? {
        let map = font.program.characterMap
        let honorsSelectors = selectors != .ignored
        return { character, selector in
            guard honorsSelectors, VariationSequences.isSelector(selector), VariationSequences.contains(character, selector) else {
                return map.variationGlyph(character, selector: selector)
            }
            if let glyph = map.variationGlyph(character, selector: selector) { return glyph }
            let base = font.glyph(character)
            guard base != 0 else { return nil }
            let isPresentationRight: Bool
            switch selector {
            case 0xFE0E: isPresentationRight = !font.program.hasColorTable
            case 0xFE0F: isPresentationRight = font.program.hasColorTable
            default: isPresentationRight = false
            }
            return isPresentationRight ? base : SegmentShaper.unmatchedGlyph
        }
    }

    // MARK: 收结果

    /// 按簇看哪些有字形、哪些没有：有的收下，没有的排队等下一款字体
    private mutating func extract(_ piece: Range<Int>, _ font: SizedFont, into result: inout ShapeResult) {
        guard buffer.count > 0 else { return }
        enum State { case unknown, shaped, missing }
        var current = State.unknown, previous = State.unknown
        var cluster = 0, clusterStart = 0, sliceStart = 0

        for i in 0..<buffer.count {
            let glyph = buffer.info[i].codepoint, glyphCluster = Int(buffer.info[i].cluster)
            let state: State
            if glyph == 0 {
                state = .missing
            } else if glyph == font.spaceGlyph && !isFinal && text[glyphCluster] == 0x3000 {
                // 拿普通空格顶替的全角空格宽度不对，换一款真有的
                state = .missing
            } else if glyph == SegmentShaper.unmatchedGlyph {
                selectors = .unmatched
                state = .missing
            } else {
                state = .shaped
            }

            if glyphCluster == cluster {
                current = state == .shaped && current != .missing ? .shaped : .missing
                continue
            }
            if previous != current && previous != .unknown {
                finish(sliceStart..<clusterStart, isMissing: current == .shaped && !isFinal, piece, font, into: &result)
                sliceStart = clusterStart
            }
            previous = current
            clusterStart = i
            current = state
            cluster = glyphCluster
        }

        if current != previous && previous != .unknown && !isFinal {
            finish(sliceStart..<clusterStart, isMissing: current == .shaped, piece, font, into: &result)
            finish(clusterStart..<buffer.count, isMissing: current != .shaped, piece, font, into: &result)
        } else {
            finish(sliceStart..<buffer.count, isMissing: current == .missing && !isFinal, piece, font, into: &result)
        }
    }

    private mutating func finish(_ glyphs: Range<Int>, isMissing: Bool, _ piece: Range<Int>, _ font: SizedFont, into result: inout ShapeResult) {
        let info = buffer.info
        let start: Int, end: Int
        if isRightToLeft {
            start = Int(info[glyphs.upperBound - 1].cluster)
            end = glyphs.lowerBound == 0 ? piece.upperBound : Int(info[glyphs.lowerBound - 1].cluster)
        } else {
            start = Int(info[glyphs.lowerBound].cluster)
            end = glyphs.upperBound == buffer.count ? piece.upperBound : Int(info[glyphs.upperBound].cluster)
        }
        if isMissing {
            if !hasQueuedNextFont { queue.append(isLastFont && selectors == .unmatched ? .restart : .nextFont) }
            hasQueuedNextFont = true
            queue.append(.shape(start..<end))
        } else {
            var run = ShapedRun(face: font.face, start: start, end: end, isCursive: CharacterRules.isCursive(script: segment.script))
            run.fill(from: buffer, glyphs, isRightToLeft: isRightToLeft)
            result.insert(run)
        }
    }
}

extension ShapingBuffer {
    /// HarfBuzz 只看前后各 5 个字
    private static let contextLength = 5

    @inline(__always) static func replacingSurrogate(_ character: UInt32) -> UInt32 { character & 0xFFFF_F800 == 0xD800 ? 0xFFFD : character }

    func fill(_ text: [UInt16], _ range: Range<Int>, isRightToLeft: Bool) {
        reset()
        self.isRightToLeft = isRightToLeft
        var i = range.lowerBound
        while i > 0, precedingContext.count < ShapingBuffer.contextLength {
            i -= 1
            if i > 0, text[i] & 0xFC00 == 0xDC00, text[i - 1] & 0xFC00 == 0xD800 { i -= 1 }
            precedingContext.append(ShapingBuffer.replacingSurrogate(text.codePoint(at: i)))
        }
        i = range.lowerBound
        while i < range.upperBound {
            let character = text.codePoint(at: i)
            append(ShapingBuffer.replacingSurrogate(character), cluster: Int32(i))
            i += character > 0xFFFF ? 2 : 1
        }
        while i < text.count, followingContext.count < ShapingBuffer.contextLength {
            let character = text.codePoint(at: i)
            followingContext.append(ShapingBuffer.replacingSurrogate(character))
            i += character > 0xFFFF ? 2 : 1
        }
    }

    /// 捷径：字体对这些字没有任何整形规则，字形就是查表的结果。碰到需要特殊照顾的字就返回 false
    func fillPlainly(_ text: [UInt16], _ range: Range<Int>, font: ShapingFont) -> Bool {
        reset()
        isRightToLeft = false
        let definitions = font.program.definitions
        var i = range.lowerBound
        while i < range.upperBound {
            let character = text.codePoint(at: i)
            guard character & 0xFFFF_F800 != 0xD800, CharacterTraits.isPlain(character) else { return false }
            let glyph = font.glyph(character)
            if glyph == 0 && CharacterTraits.hasSubstitute(character) { return false }
            // 字体说它是记号，就算字符本身不是（Courier New Italic 的 U+02DC），宽度也要清零
            if definitions.isMark(glyph) { return false }
            append(glyph, cluster: Int32(i))
            i += character > 0xFFFF ? 2 : 1
        }
        clearPositions()
        for i in 0..<count { positions[i].xAdvance = font.advance(info[i].codepoint) }
        return true
    }
}

private extension ShapedRun {
    mutating func fill(from buffer: ShapingBuffer, _ range: Range<Int>, isRightToLeft: Bool) {
        let count = range.count, info = buffer.info + range.lowerBound, positions = buffer.positions + range.lowerBound
        glyphs = Array(unsafeUninitializedCapacity: count) { glyphs, filled in
            for i in 0..<count { (glyphs.baseAddress! + i).initialize(to: CGGlyph(truncatingIfNeeded: info[i].codepoint)) }
            filled = count
        }
        characters = Array(unsafeUninitializedCapacity: count) { characters, filled in
            for i in 0..<count { (characters.baseAddress! + i).initialize(to: info[i].cluster) }
            filled = count
        }
        var total: Int64 = 0
        advances = Array(unsafeUninitializedCapacity: count) { advances, filled in
            for i in 0..<count {
                (advances.baseAddress! + i).initialize(to: positions[i].xAdvance)
                total += Int64(positions[i].xAdvance)
            }
            filled = count
        }
        // 一截的开头总能断；一个簇的内部总不能断
        let leading = isRightToLeft ? count - 1 : 0, neighbour = isRightToLeft ? 1 : -1
        safeToBreak = Array(unsafeUninitializedCapacity: count) { safe, filled in
            for i in 0..<count {
                let isSafe = i == leading || info[i].cluster != info[i + neighbour].cluster && info[i].mask & GlyphFlag.unsafeToBreak == 0
                (safe.baseAddress! + i).initialize(to: isSafe)
            }
            filled = count
        }
        if (0..<count).contains(where: { positions[$0].xOffset != 0 || positions[$0].yOffset != 0 }) {
            offsets = (0..<count).map { CGVector(dx: CGFloat(Float(positions[$0].xOffset) / 65536), dy: CGFloat(-Float(positions[$0].yOffset) / 65536)) }
        }
        width = Float(max(total, 0)) / 65536
    }
}
