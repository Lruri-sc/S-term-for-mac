/// 一串要匹配的字形 / 类别 / 覆盖表
struct SequencePattern {
    enum Kind { case glyphs, classes, coverages }
    let kind: Kind
    /// 逐项的 u16 值（glyphs / classes）
    let values: FontData
    /// classes：类别表；coverages：覆盖表偏移的起算点
    let reference: FontData
    /// coverages：第一个偏移在 reference 里的位置
    var coverageStart = 0

    @inline(__always) func matches(_ glyph: UInt32, at index: Int) -> Bool {
        switch kind {
        case .glyphs: return Int(glyph) == values.u16(index * 2)
        case .classes: return glyphClass(reference, glyph) == values.u16(index * 2)
        case .coverages: return coverageIndex(reference.table16(index * 2 + coverageStart), glyph) >= 0
        }
    }
}

/// 跑 GSUB / GPOS 查找表时的上下文（对应 hb_ot_apply_context_t）：跳过哪些字形、怎么往前后匹配
final class LookupContext {
    static let maximumContextLength = 64

    let font: ShapingFont
    let buffer: ShapingBuffer
    let definitions: GlyphDefinitions
    let table: LayoutTable
    let isSubstitution: Bool

    // 关掉运行时独占检查的理由同 ShapingBuffer
    @exclusivity(unchecked) var lookupMask: UInt32 = 0
    @exclusivity(unchecked) var lookupProperties = 0
    @exclusivity(unchecked) var autoZWNJ = true
    @exclusivity(unchecked) var autoZWJ = true
    var isRandom = false
    @exclusivity(unchecked) var bufferDigest: GlyphDigest
    private var randomState: UInt64 = 1

    /// 记号往回找基字的进度，避免每个记号都从头找
    var lastBase = -1
    var lastBaseUntil = 0

    @exclusivity(unchecked) private(set) var nestingLevel = 0
    /// 坏字体的规则可以互相引用、指数膨胀，封个顶
    private var operationsLeft: Int
    /// 每层嵌套各用一段，避免在热路径上分配数组
    private let positionStorage: UnsafeMutablePointer<Int>
    private static let maximumNesting = 64

    init(table: LayoutTable, font: ShapingFont, buffer: ShapingBuffer) {
        self.table = table
        self.font = font
        self.buffer = buffer
        definitions = font.program.definitions
        isSubstitution = table.isSubstitution
        bufferDigest = buffer.digest()
        operationsLeft = max(buffer.count * 64, 16384)
        positionStorage = .allocate(capacity: (LookupContext.maximumNesting + 1) * LookupContext.maximumContextLength)
    }

    deinit { positionStorage.deallocate() }

    // MARK: 跑一张查找表

    func run(_ stages: ArraySlice<[FeatureMap.Lookup]>) {
        for stage in stages {
            for entry in stage {
                guard let lookup = table.lookup(entry.index), lookup.digest.mayIntersect(bufferDigest) else { continue }
                lookupMask = entry.mask
                autoZWNJ = entry.autoZWNJ
                autoZWJ = entry.autoZWJ
                isRandom = entry.isRandom
                lookupProperties = lookup.properties
                lastBase = -1
                lastBaseUntil = 0
                apply(lookup)
            }
        }
    }

    private func apply(_ lookup: LayoutLookup) {
        guard buffer.count > 0, lookupMask != 0 else { return }
        if lookup.isReverse {
            buffer.index = buffer.count - 1
            while buffer.index >= 0 {
                if canStart(lookup) { _ = applyOnce(lookup) }
                buffer.index -= 1
            }
            buffer.index = 0
            return
        }
        if isSubstitution { buffer.clearOutput() } else { buffer.index = 0 }
        while buffer.index < buffer.count {
            if !(canStart(lookup) && applyOnce(lookup)) { buffer.nextGlyph() }
        }
        if isSubstitution { buffer.sync() }
    }

    @inline(__always) private func canStart(_ lookup: LayoutLookup) -> Bool {
        let glyph = buffer.info[buffer.index]
        return lookup.digest.mayContain(glyph.codepoint) && glyph.mask & lookupMask != 0 && isEligible(glyph, lookupProperties)
    }

    @inline(__always) private func applyOnce(_ lookup: LayoutLookup) -> Bool {
        let glyph = buffer.info[buffer.index].codepoint
        for subtable in lookup.subtables where subtable.digest.mayContain(glyph) {
            if isSubstitution ? substitute(subtable) : position(subtable) { return true }
        }
        return false
    }

    /// 上下文规则里点名的查找表：在当前位置跑一次
    private func recurse(into lookupIndex: Int) -> Bool {
        operationsLeft -= 1
        guard operationsLeft > 0, nestingLevel < LookupContext.maximumNesting, let lookup = table.lookup(lookupIndex) else { return false }
        let savedProperties = lookupProperties
        lookupProperties = lookup.properties
        nestingLevel += 1
        defer {
            nestingLevel -= 1
            lookupProperties = savedProperties
        }
        return applyOnce(lookup)
    }

    func random() -> UInt32 {
        randomState = randomState * 48271 % 2147483647
        return UInt32(randomState)
    }

    // MARK: 跳过规则

    @inline(__always) func isEligible(_ glyph: GlyphInfo, _ properties: Int) -> Bool {
        if Int(glyph.glyphProperties) & properties & LookupFlag.ignoreFlags != 0 { return false }
        guard glyph.isMarkGlyph else { return true }
        if properties & LookupFlag.useMarkFilteringSet != 0 { return definitions.markSet(properties >> 16, contains: glyph.codepoint) }
        let wanted = properties & LookupFlag.markAttachmentType
        return wanted == 0 || wanted == Int(glyph.glyphProperties) & LookupFlag.markAttachmentType
    }

    enum Match { case match, mismatch, skip }

    /// 在缓冲区里往前 / 往后找下一个没被忽略的字形
    struct SkippingIterator {
        var properties: Int
        let mask: UInt32
        let ignoresZWNJ: Bool
        let ignoresZWJ: Bool
        let ignoresHidden: Bool
        var index: Int
    }

    @inline(__always) func inputIterator(from index: Int) -> SkippingIterator {
        SkippingIterator(
            properties: lookupProperties, mask: lookupMask, ignoresZWNJ: !isSubstitution, ignoresZWJ: autoZWJ, ignoresHidden: !isSubstitution, index: index)
    }

    /// 看上下文时不受特性范围限制，ZWJ 也总是跳过
    @inline(__always) private func contextIterator(from index: Int) -> SkippingIterator {
        SkippingIterator(
            properties: lookupProperties, mask: .max, ignoresZWNJ: !isSubstitution || autoZWNJ, ignoresZWJ: true, ignoresHidden: !isSubstitution, index: index)
    }

    @inline(__always)
    func test(_ glyph: GlyphInfo, _ iterator: SkippingIterator, _ pattern: SequencePattern?, _ patternIndex: Int) -> Match {
        guard isEligible(glyph, iterator.properties) else { return .skip }
        let mayBeSkipped = glyph.isDefaultIgnorable
            && (iterator.ignoresZWNJ || !glyph.isZWNJ) && (iterator.ignoresZWJ || !glyph.isZWJ) && (iterator.ignoresHidden || !glyph.isHidden)
        if glyph.mask & iterator.mask != 0 {
            if let pattern {
                if pattern.matches(glyph.codepoint, at: patternIndex) { return .match }
            } else if !mayBeSkipped {
                return .match
            }
        }
        return mayBeSkipped ? .skip : .mismatch
    }

    @inline(__always)
    func advance(_ iterator: inout SkippingIterator, _ pattern: SequencePattern?, _ patternIndex: Int) -> Bool {
        let end = buffer.count
        while iterator.index + 1 < end {
            iterator.index += 1
            switch test(buffer.info[iterator.index], iterator, pattern, patternIndex) {
            case .match: return true
            case .mismatch: return false
            case .skip: continue
            }
        }
        return false
    }

    @inline(__always)
    func retreat(_ iterator: inout SkippingIterator, _ pattern: SequencePattern?, _ patternIndex: Int) -> Bool {
        let column = buffer.backtrackInfo
        while iterator.index > 0 {
            iterator.index -= 1
            switch test(column[iterator.index], iterator, pattern, patternIndex) {
            case .match: return true
            case .mismatch: return false
            case .skip: continue
            }
        }
        return false
    }

    // MARK: 序列匹配

    private var positionSlots: UnsafeMutablePointer<Int> { positionStorage + nestingLevel * LookupContext.maximumContextLength }

    struct InputMatch {
        let positions: UnsafeMutablePointer<Int>
        let count: Int
        var end: Int
        let componentCount: Int
    }

    /// 从当前字形起匹配 count 个字形（第一个已经由覆盖表确认）
    func matchInput(count: Int, _ pattern: SequencePattern) -> InputMatch? {
        let positions = positionSlots
        let first = buffer.info[buffer.index]
        if count == 1 {
            positions[0] = buffer.index
            return InputMatch(positions: positions, count: 1, end: buffer.index + 1, componentCount: first.ligatureComponentCount)
        }
        guard count <= LookupContext.maximumContextLength else { return nil }
        // 几个记号要连成一个：只允许属于同一个连字的同一个部件，
        // 或者它们所在的基字连字在这张查找表里是被忽略的
        let firstLigature = first.ligatureID, firstComponent = first.ligatureComponent
        var mayCrossLigature: Bool?
        var total = first.ligatureComponentCount
        var iterator = inputIterator(from: buffer.index)
        for i in 1..<count {
            guard advance(&iterator, pattern, i - 1) else { return nil }
            positions[i] = iterator.index
            let glyph = buffer.info[iterator.index]
            let ligature = glyph.ligatureID, component = glyph.ligatureComponent
            if firstLigature != 0, firstComponent != 0 {
                if firstLigature != ligature || firstComponent != component {
                    let allowed = mayCrossLigature ?? isBaseLigatureIgnored(firstLigature)
                    mayCrossLigature = allowed
                    if !allowed { return nil }
                }
            } else if ligature != 0, component != 0, ligature != firstLigature {
                return nil
            }
            total += glyph.ligatureComponentCount
        }
        positions[0] = buffer.index
        return InputMatch(positions: positions, count: count, end: iterator.index + 1, componentCount: total)
    }

    private func isBaseLigatureIgnored(_ ligature: UInt8) -> Bool {
        var i = buffer.outCount
        while i > 0, buffer.out[i - 1].ligatureID == ligature {
            if buffer.out[i - 1].ligatureComponent == 0 { return !isEligible(buffer.out[i - 1], lookupProperties) }
            i -= 1
        }
        return false
    }

    /// 返回最前面那个匹配到的字形的下标
    func matchBacktrack(count: Int, _ pattern: SequencePattern) -> Int? {
        var iterator = contextIterator(from: buffer.backtrackCount)
        for i in 0..<count where !retreat(&iterator, pattern, i) { return nil }
        return iterator.index
    }

    /// 返回最后一个匹配到的字形之后的下标
    func matchLookahead(count: Int, _ pattern: SequencePattern, from end: Int) -> Int? {
        var iterator = contextIterator(from: end - 1)
        for i in 0..<count where !advance(&iterator, pattern, i) { return nil }
        return iterator.index + 1
    }

    // MARK: 连字

    /// 把匹配到的几个字形换成一个；夹在中间的记号留在后面，并记住各自属于哪个部件
    func ligate(_ match: InputMatch, into glyph: UInt32) {
        let positions = match.positions
        buffer.mergeClusters(buffer.index, match.end)
        var isBaseLigature = buffer.info[positions[0]].isBaseGlyph, isMarkLigature = buffer.info[positions[0]].isMarkGlyph
        for i in 1..<match.count where !buffer.info[positions[i]].isMarkGlyph {
            isBaseLigature = false
            isMarkLigature = false
            break
        }
        let isLigature = !isBaseLigature && !isMarkLigature
        let identifier = isLigature ? allocateLigatureID() : 0
        var lastID = buffer.current.ligatureID
        var lastCount = buffer.current.ligatureComponentCount
        var componentsSoFar = lastCount
        if isLigature {
            buffer.current.setLigature(id: identifier, components: match.componentCount)
            if buffer.current.category == GeneralCategory.nonspacingMark { buffer.current.category = GeneralCategory.otherLetter }
        }
        setGlyphClass(&buffer.info[buffer.index], glyph, guess: isLigature ? GlyphBits.ligature : 0, isLigature: true)
        buffer.replaceGlyph(glyph)

        func reassign(_ mark: inout GlyphInfo) {
            let own = Int(mark.ligatureComponent)
            mark.setLigatureMark(id: identifier, component: componentsSoFar - lastCount + min(own == 0 ? lastCount : own, lastCount))
        }
        for i in 1..<match.count {
            while buffer.index < positions[i] {
                if isLigature { reassign(&buffer.info[buffer.index]) }
                buffer.nextGlyph()
            }
            lastID = buffer.current.ligatureID
            lastCount = buffer.current.ligatureComponentCount
            componentsSoFar += lastCount
            buffer.skipGlyph()
        }
        if !isMarkLigature, lastID != 0 {
            var i = buffer.index
            while i < buffer.count, buffer.info[i].ligatureID == lastID, buffer.info[i].ligatureComponent != 0 {
                reassign(&buffer.info[i])
                i += 1
            }
        }
    }

    func allocateLigatureID() -> UInt8 {
        while true {
            let identifier = buffer.nextSerial() & 7
            if identifier != 0 { return identifier }
        }
    }

    func setGlyphClass(_ info: inout GlyphInfo, _ glyph: UInt32, guess: UInt16 = 0, isLigature: Bool = false, isComponent: Bool = false) {
        bufferDigest.insert(glyph)
        var properties = info.glyphProperties | GlyphBits.substituted
        if isLigature { properties = (properties | GlyphBits.ligated) & ~GlyphBits.multiplied }
        if isComponent { properties |= GlyphBits.multiplied }
        if definitions.hasGlyphClasses {
            properties = properties & GlyphBits.preserved | definitions.properties(of: glyph)
        } else if guess != 0 {
            properties = properties & GlyphBits.preserved | guess
        }
        info.glyphProperties = properties
    }

    func replaceGlyph(_ glyph: UInt32) {
        setGlyphClass(&buffer.info[buffer.index], glyph)
        buffer.replaceGlyph(glyph)
    }

    // MARK: 上下文规则

    /// 上下文匹配上以后，在匹配到的各个位置上依次跑记录里的查找表
    private func applyRecords(_ match: InputMatch, count recordCount: Int, records: FontData) {
        let positions = match.positions
        var count = match.count
        // 位置都换算成输出列的下标：前面的查找表会增删字形
        let shift = buffer.backtrackCount - buffer.index
        for i in 0..<count { positions[i] += shift }
        var end = match.end + shift
        for record in 0..<recordCount {
            let sequenceIndex = records.u16(record * 4)
            guard sequenceIndex < count else { continue }
            let before = buffer.backtrackCount + buffer.lookaheadCount
            guard positions[sequenceIndex] < before else { continue }
            buffer.move(to: positions[sequenceIndex])
            guard recurse(into: records.u16(record * 4 + 2)) else { continue }
            var delta = buffer.backtrackCount + buffer.lookaheadCount - before
            guard delta != 0 else { continue }
            end += delta
            if end < positions[sequenceIndex] {
                delta += positions[sequenceIndex] - end
                end = positions[sequenceIndex]
            }
            var next = sequenceIndex + 1
            if delta > 0 {
                if delta + count > LookupContext.maximumContextLength { break }
            } else {
                delta = max(delta, next - count)
                next -= delta
            }
            let moved = count - next
            if moved > 0 { (positions + next + delta).update(from: positions + next, count: moved) }
            next += delta
            count += delta
            if sequenceIndex + 1 < next {
                for i in (sequenceIndex + 1)..<next { positions[i] = positions[i - 1] + 1 }
            }
            while next < count {
                positions[next] += delta
                next += 1
            }
        }
        buffer.move(to: end)
    }

    /// 上下文子表（GSUB 5 / GPOS 7）
    func applyContext(_ subtable: LookupSubtable) -> Bool {
        let data = subtable.data
        let glyph = buffer.info[buffer.index].codepoint
        switch subtable.format {
        case 1, 2:
            let covered = coverageIndex(data.table16(2), glyph)
            guard covered >= 0 else { return false }
            let classes = subtable.format == 2 ? data.table16(4) : .empty
            let listStart = subtable.format == 2 ? 6 : 4
            let row = subtable.format == 2 ? glyphClass(classes, glyph) : covered
            guard row < data.u16(listStart) else { return false }
            let rules = data.table16(listStart + 2 + row * 2)
            let kind: SequencePattern.Kind = subtable.format == 2 ? .classes : .glyphs
            for i in 0..<rules.u16(0) {
                let rule = rules.table16(2 + i * 2)
                let count = rule.u16(0), recordCount = rule.u16(2)
                guard count > 0 else { continue }
                let pattern = SequencePattern(kind: kind, values: rule.from(4), reference: classes)
                if applyContextRule(count, pattern, recordCount, rule.from(4 + (count - 1) * 2)) { return true }
            }
            return false
        case 3:
            guard coverageIndex(data.table16(6), glyph) >= 0 else { return false }
            let count = data.u16(2), recordCount = data.u16(4)
            guard count > 0 else { return false }
            let pattern = SequencePattern(kind: .coverages, values: .empty, reference: data, coverageStart: 8)
            return applyContextRule(count, pattern, recordCount, data.from(6 + count * 2))
        default:
            return false
        }
    }

    private func applyContextRule(_ count: Int, _ pattern: SequencePattern, _ recordCount: Int, _ records: FontData) -> Bool {
        guard let match = matchInput(count: count, pattern) else { return false }
        buffer.markUnsafeToBreak(buffer.index, match.end)
        applyRecords(match, count: recordCount, records: records)
        return true
    }

    /// 带前后文的上下文子表（GSUB 6 / GPOS 8）
    func applyChainContext(_ subtable: LookupSubtable) -> Bool {
        let data = subtable.data
        let glyph = buffer.info[buffer.index].codepoint
        switch subtable.format {
        case 1, 2:
            let covered = coverageIndex(data.table16(2), glyph)
            guard covered >= 0 else { return false }
            let isClassBased = subtable.format == 2
            let backtrackClasses = isClassBased ? data.table16(4) : .empty
            let inputClasses = isClassBased ? data.table16(6) : .empty
            let lookaheadClasses = isClassBased ? data.table16(8) : .empty
            let listStart = isClassBased ? 10 : 4
            let row = isClassBased ? glyphClass(inputClasses, glyph) : covered
            guard row < data.u16(listStart) else { return false }
            let rules = data.table16(listStart + 2 + row * 2)
            let kind: SequencePattern.Kind = isClassBased ? .classes : .glyphs
            for i in 0..<rules.u16(0) {
                let rule = rules.table16(2 + i * 2)
                let backtrackCount = rule.u16(0)
                let inputStart = 2 + backtrackCount * 2, inputCount = rule.u16(inputStart)
                guard inputCount > 0 else { continue }
                let lookaheadStart = inputStart + 2 + (inputCount - 1) * 2, lookaheadCount = rule.u16(lookaheadStart)
                let recordStart = lookaheadStart + 2 + lookaheadCount * 2
                if applyChainRule(
                    backtrackCount, SequencePattern(kind: kind, values: rule.from(2), reference: backtrackClasses),
                    inputCount, SequencePattern(kind: kind, values: rule.from(inputStart + 2), reference: inputClasses),
                    lookaheadCount, SequencePattern(kind: kind, values: rule.from(lookaheadStart + 2), reference: lookaheadClasses),
                    rule.u16(recordStart), rule.from(recordStart + 2)) { return true }
            }
            return false
        case 3:
            let backtrackCount = data.u16(2)
            let inputStart = 4 + backtrackCount * 2, inputCount = data.u16(inputStart)
            guard inputCount > 0, coverageIndex(data.table16(inputStart + 2), glyph) >= 0 else { return false }
            let lookaheadStart = inputStart + 2 + inputCount * 2, lookaheadCount = data.u16(lookaheadStart)
            let recordStart = lookaheadStart + 2 + lookaheadCount * 2
            return applyChainRule(
                backtrackCount, SequencePattern(kind: .coverages, values: .empty, reference: data, coverageStart: 4),
                inputCount, SequencePattern(kind: .coverages, values: .empty, reference: data, coverageStart: inputStart + 4),
                lookaheadCount, SequencePattern(kind: .coverages, values: .empty, reference: data, coverageStart: lookaheadStart + 2),
                data.u16(recordStart), data.from(recordStart + 2))
        default:
            return false
        }
    }

    private func applyChainRule(
        _ backtrackCount: Int, _ backtrack: SequencePattern, _ inputCount: Int, _ input: SequencePattern,
        _ lookaheadCount: Int, _ lookahead: SequencePattern, _ recordCount: Int, _ records: FontData
    ) -> Bool {
        guard let match = matchInput(count: inputCount, input),
              let end = matchLookahead(count: lookaheadCount, lookahead, from: match.end),
              let start = matchBacktrack(count: backtrackCount, backtrack) else { return false }
        buffer.markUnsafeToBreakFromOutput(start, end)
        applyRecords(match, count: recordCount, records: records)
        return true
    }
}
