enum HangulShaping {
    private static let leadBase: UInt32 = 0x1100, vowelBase: UInt32 = 0x1161, trailBase: UInt32 = 0x11A7, syllableBase: UInt32 = 0xAC00
    private static let vowelCount: UInt32 = 21, trailCount: UInt32 = 28

    private static func isLead(_ c: UInt32) -> Bool { (0x1100...0x115F).contains(c) || (0xA960...0xA97C).contains(c) }
    private static func isVowel(_ c: UInt32) -> Bool { (0x1160...0x11A7).contains(c) || (0xD7B0...0xD7C6).contains(c) }
    private static func isTrail(_ c: UInt32) -> Bool { (0x11A8...0x11FF).contains(c) || (0xD7CB...0xD7FB).contains(c) }
    private static func isCombiningTrail(_ c: UInt32) -> Bool { (0x11A8...0x11C2).contains(c) }

    private static func isZeroWidth(_ character: UInt32, _ font: ShapingFont) -> Bool {
        let glyph = font.glyph(character)
        return glyph != 0 && font.advance(glyph) == 0
    }

    /// 字母尽量拼成现成的音节；拼不成就标上初声 / 中声 / 终声，交给字体的 ljmo / vjmo / tjmo
    static func preprocess(_ buffer: ShapingBuffer, _ font: ShapingFont) {
        buffer.clearOutput()
        var start = 0, end = 0
        let count = buffer.count
        while buffer.index < count {
            let character = buffer.current.codepoint
            if character == 0x302E || character == 0x302F {
                placeToneMark(buffer, font, character, start, end)
                start = buffer.outCount
                end = start
                continue
            }
            start = buffer.outCount
            if isLead(character), buffer.index + 1 < count, isVowel(buffer.info[buffer.index + 1].codepoint) {
                end = composeJamo(buffer, font, start)
                continue
            }
            if (0xAC00...0xD7A3).contains(character), let newEnd = adjustSyllable(buffer, font, start) {
                end = newEnd
                if buffer.outCount == newEnd, newEnd > start + 1 || buffer.out[start].codepoint != character { continue }
            }
            buffer.nextGlyph()
        }
        buffer.sync()
    }

    private static func placeToneMark(_ buffer: ShapingBuffer, _ font: ShapingFont, _ mark: UInt32, _ start: Int, _ end: Int) {
        if start < end, end == buffer.outCount {
            // 声调符跟在音节后面，但要画在它左边
            buffer.markUnsafeToBreakFromOutput(start, buffer.index)
            buffer.nextGlyph()
            guard !isZeroWidth(mark, font) else { return }
            buffer.mergeOutClusters(start, end + 1)
            let tone = buffer.out[end]
            for i in stride(from: end, to: start, by: -1) { buffer.out[i] = buffer.out[i - 1] }
            buffer.out[start] = tone
        } else if font.glyph(0x25CC) != 0 {
            buffer.replaceGlyphs(1, with: isZeroWidth(mark, font) ? [0x25CC, mark] : [mark, 0x25CC])
        } else {
            buffer.nextGlyph()
        }
    }

    private static func composeJamo(_ buffer: ShapingBuffer, _ font: ShapingFont, _ start: Int) -> Int {
        let lead = buffer.current.codepoint, vowel = buffer.info[buffer.index + 1].codepoint
        var trail: UInt32 = 0
        if buffer.index + 2 < buffer.count, isTrail(buffer.info[buffer.index + 2].codepoint) { trail = buffer.info[buffer.index + 2].codepoint }
        let length = trail != 0 ? 3 : 2
        buffer.markUnsafeToBreak(buffer.index, buffer.index + length)
        if (0x1100...0x1112).contains(lead), (0x1161...0x1175).contains(vowel), trail == 0 || isCombiningTrail(trail) {
            let syllable = syllableBase + (lead - leadBase) * vowelCount * trailCount + (vowel - vowelBase) * trailCount + (trail == 0 ? 0 : trail - trailBase)
            if font.glyph(syllable) != 0 {
                buffer.replaceGlyphs(length, with: [syllable])
                return start + 1
            }
        }
        for form in 1...length {
            buffer.current.shaperMark = UInt8(form)
            buffer.nextGlyph()
        }
        buffer.mergeOutClusters(start, start + length)
        return start + length
    }

    /// 现成的音节：后面跟着终声就并进去；字体里没有这个音节就拆成字母。返回 nil 表示原样照抄
    private static func adjustSyllable(_ buffer: ShapingBuffer, _ font: ShapingFont, _ start: Int) -> Int? {
        let syllable = buffer.current.codepoint
        let hasGlyph = font.glyph(syllable) != 0
        let index = syllable - syllableBase
        let trailIndex = index % trailCount
        let next = buffer.index + 1 < buffer.count ? buffer.info[buffer.index + 1].codepoint : 0
        if trailIndex == 0, isCombiningTrail(next) {
            let combined = syllable + next - trailBase
            if font.glyph(combined) != 0 {
                buffer.replaceGlyphs(2, with: [combined])
                return start + 1
            }
            buffer.markUnsafeToBreak(buffer.index, buffer.index + 2)
        }
        let isFollowedByTrail = trailIndex == 0 && isTrail(next)
        if !hasGlyph || isFollowedByTrail {
            var letters = [leadBase + index / (vowelCount * trailCount), vowelBase + index % (vowelCount * trailCount) / trailCount]
            if trailIndex != 0 { letters.append(trailBase + trailIndex) }
            if letters.allSatisfy({ font.glyph($0) != 0 }) {
                buffer.replaceGlyphs(1, with: letters)
                var length = letters.count
                if hasGlyph, trailIndex == 0 {
                    buffer.nextGlyph()
                    length += 1
                }
                for i in 0..<length { buffer.out[start + i].shaperMark = UInt8(min(i, 2) + 1) }
                buffer.mergeOutClusters(start, start + length)
                return start + length
            }
            if isFollowedByTrail { buffer.markUnsafeToBreak(buffer.index, buffer.index + 2) }
        }
        return hasGlyph ? start + 1 : nil
    }

    static func setUpMasks(_ buffer: ShapingBuffer, _ plan: ShapePlan) {
        let masks = [0] + ScriptShaper.hangulForms.map { plan.map.oneMask($0) }
        let contextualAlternates = plan.map.oneMask(tag("calt"))
        for i in 0..<buffer.count {
            let character = buffer.info[i].codepoint
            buffer.info[i].mask |= masks[Int(buffer.info[i].shaperMark)]
            if isLead(character) || isVowel(character) || isTrail(character) { buffer.info[i].mask &= ~contextualAlternates }
        }
    }
}
