/// GSUB 各类子表
extension LookupContext {
    func substitute(_ subtable: LookupSubtable) -> Bool {
        let data = subtable.data
        switch subtable.type {
        case 1: return substituteSingle(data)
        case 2: return substituteMultiple(data)
        case 3: return substituteAlternate(data)
        case 4: return substituteLigature(data)
        case 5: return applyContext(subtable)
        case 6: return applyChainContext(subtable)
        case 8: return substituteReverseChain(data)
        default: return false
        }
    }

    private func substituteSingle(_ data: FontData) -> Bool {
        let glyph = buffer.info[buffer.index].codepoint
        let covered = coverageIndex(data.table16(2), glyph)
        guard covered >= 0 else { return false }
        switch data.u16(0) {
        case 1:
            replaceGlyph(UInt32((Int(glyph) + data.i16(4)) & 0xFFFF))
        case 2:
            guard covered < data.u16(4) else { return false }
            replaceGlyph(UInt32(data.u16(6 + covered * 2)))
        default:
            return false
        }
        return true
    }

    private func substituteMultiple(_ data: FontData) -> Bool {
        let covered = coverageIndex(data.table16(2), buffer.info[buffer.index].codepoint)
        guard covered >= 0, data.u16(0) == 1 else { return false }
        let sequence = covered < data.u16(4) ? data.table16(6 + covered * 2) : .empty
        let count = sequence.u16(0)
        if count == 1 {
            replaceGlyph(UInt32(sequence.u16(2)))
            return true
        }
        if count == 0 {
            buffer.deleteGlyph()
            return true
        }
        guard buffer.hasRoom(for: count) else { return false }
        let guess = buffer.current.isLigatureGlyph ? GlyphBits.base : 0
        let belongsToLigature = buffer.current.ligatureID != 0
        for i in 0..<count {
            if !belongsToLigature { buffer.current.setLigatureMark(id: 0, component: i) }
            let glyph = UInt32(sequence.u16(2 + i * 2))
            setGlyphClass(&buffer.info[buffer.index], glyph, guess: guess, isComponent: true)
            buffer.outputGlyph(glyph)
        }
        buffer.skipGlyph()
        return true
    }

    private func substituteAlternate(_ data: FontData) -> Bool {
        let covered = coverageIndex(data.table16(2), buffer.info[buffer.index].codepoint)
        guard covered >= 0, data.u16(0) == 1 else { return false }
        let alternates = covered < data.u16(4) ? data.table16(6 + covered * 2) : .empty
        let count = alternates.u16(0)
        guard count > 0 else { return false }
        var choice = Int((lookupMask & buffer.current.mask) >> UInt32(lookupMask.trailingZeroBitCount))
        if choice == 255, isRandom {
            buffer.markUnsafeToBreak(0, buffer.count)
            choice = Int(random()) % count + 1
        }
        guard choice > 0, choice <= count else { return false }
        replaceGlyph(UInt32(alternates.u16(2 + (choice - 1) * 2)))
        return true
    }

    private func substituteLigature(_ data: FontData) -> Bool {
        let covered = coverageIndex(data.table16(2), buffer.info[buffer.index].codepoint)
        guard covered >= 0, data.u16(0) == 1, covered < data.u16(4) else { return false }
        let ligatures = data.table16(6 + covered * 2)
        for i in 0..<ligatures.u16(0) {
            let ligature = ligatures.table16(2 + i * 2)
            let count = ligature.u16(2)
            guard count > 0 else { continue }
            if count == 1 {
                replaceGlyph(UInt32(ligature.u16(0)))
                return true
            }
            guard let match = matchInput(count: count, SequencePattern(kind: .glyphs, values: ligature.from(4), reference: .empty)) else { continue }
            ligate(match, into: UInt32(ligature.u16(0)))
            return true
        }
        return false
    }

    /// 从后往前逐个替换；只能直接跑，不能被上下文规则调用
    private func substituteReverseChain(_ data: FontData) -> Bool {
        let covered = coverageIndex(data.table16(2), buffer.info[buffer.index].codepoint)
        guard covered >= 0, data.u16(0) == 1, nestingLevel == 0 else { return false }
        let backtrackCount = data.u16(4)
        let lookaheadStart = 6 + backtrackCount * 2, lookaheadCount = data.u16(lookaheadStart)
        let substituteStart = lookaheadStart + 2 + lookaheadCount * 2
        guard covered < data.u16(substituteStart) else { return false }
        let backtrack = SequencePattern(kind: .coverages, values: .empty, reference: data, coverageStart: 6)
        let lookahead = SequencePattern(kind: .coverages, values: .empty, reference: data, coverageStart: lookaheadStart + 2)
        guard let start = matchBacktrack(count: backtrackCount, backtrack),
              let end = matchLookahead(count: lookaheadCount, lookahead, from: buffer.index + 1) else { return false }
        buffer.markUnsafeToBreakFromOutput(start, end)
        let glyph = UInt32(data.u16(substituteStart + 2 + covered * 2))
        setGlyphClass(&buffer.info[buffer.index], glyph)
        buffer.current.codepoint = glyph
        return true
    }
}
