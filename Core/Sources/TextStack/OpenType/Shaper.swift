/// 把缓冲区里的一段文字（同字体、同文种、同方向）变成字形和位置（对应 hb_ot_shape_internal）。
/// 结果按视觉顺序从左到右留在缓冲区里。
struct Shaper {
    let buffer: ShapingBuffer
    let font: ShapingFont
    let plan: ShapePlan
    let variationGlyph: (UInt32, UInt32) -> UInt32?
    /// 要挤成半角的字（簇号）
    var halfWidthClusters: [Range<Int32>] = []

    func run() {
        let isTargetRightToLeft = buffer.isRightToLeft
        buffer.limitGrowth()
        prepareCharacters()
        if plan.shaper.isSyllabic, SyllabicShaping(buffer: buffer, font: font, plan: plan).run() {
            applyTracking()
            return
        }
        ensureNativeDirection()
        plan.shaper.preprocess(buffer, font, plan: plan)

        if isTargetRightToLeft { mirror() }
        let normalizer = Normalizer(buffer: buffer, font: font, plan: plan, variationGlyph: variationGlyph)
        let usesFallbackSpaces = normalizer.run()
        setUpMasks()
        if plan.positionsMarksByFallback { MarkPositioning.recategorize(buffer) }
        for i in 0..<buffer.count { buffer.info[i].codepoint = buffer.info[i].glyph }
        substitute()

        if plan.usesMetamorphosis && plan.usesPositioning { removeDeletedGlyphs() }
        position(usesFallbackSpaces: usesFallbackSpaces)
        if buffer.isRightToLeft { buffer.reverse() }
        if plan.usesMetamorphosis && !plan.usesPositioning { removeDeletedGlyphs() }
        hideIgnorables()
        if plan.shaper == .arabic { ArabicShaping.stretch(buffer, font) }
        spreadFlagsOverClusters()
        buffer.isRightToLeft = isTargetRightToLeft
    }

    // MARK: 字符

    private func prepareCharacters() {
        let count = buffer.count
        var hasContinuations = false
        var i = 0
        while i < count {
            let character = buffer.info[i].codepoint
            buffer.info[i].mask = plan.map.globalMask
            buffer.info[i].unicodeProperties = CharacterTraits.properties(character)
            var isContinuation = buffer.info[i].isContinuation
            switch character {
            case 0..<0x200D: break
            case 0x1F3FB...0x1F3FF, 0xFF9E...0xFF9F, 0xE0020...0xE007F:
                isContinuation = true
            case 0x1F1E6...0x1F1FF:
                isContinuation = i > 0 && CharacterTraits.isRegionalIndicator(buffer.info[i - 1].codepoint) && !buffer.info[i - 1].isContinuation
            case 0x200D:
                isContinuation = true
                if i + 1 < count, CharacterTraits.isExtendedPictographic(buffer.info[i + 1].codepoint) {
                    buffer.info[i].unicodeProperties |= UnicodeBits.continuation
                    i += 1
                    buffer.info[i].mask = plan.map.globalMask
                    buffer.info[i].unicodeProperties = CharacterTraits.properties(buffer.info[i].codepoint)
                }
            default: break
            }
            if isContinuation {
                buffer.info[i].unicodeProperties |= UnicodeBits.continuation
                hasContinuations = true
            }
            i += 1
        }
        if hasContinuations { forEachGrapheme { buffer.mergeClusters($0, $1) } }
    }

    private func forEachGrapheme(_ body: (Int, Int) -> Void) {
        var start = 0
        while start < buffer.count {
            var end = start + 1
            while end < buffer.count, buffer.info[end].isContinuation { end += 1 }
            body(start, end)
            start = end
        }
    }

    /// 每个文种一律按它自己的方向整形，最后再翻回来；从右往左的文种里只有数字的一段除外
    private func ensureNativeDirection() {
        var isNativelyRightToLeft = Shaper.isRightToLeft(script: plan.script)
        if isNativelyRightToLeft && !buffer.isRightToLeft {
            var hasNumber = false, hasLetter = false
            for i in 0..<buffer.count {
                if GeneralCategory.isLetter(buffer.info[i].category) { hasLetter = true }
                if buffer.info[i].category == GeneralCategory.decimalNumber || CharacterTraits.isRegionalIndicator(buffer.info[i].codepoint) { hasNumber = true }
            }
            if hasNumber && !hasLetter { isNativelyRightToLeft = false }
        }
        guard buffer.isRightToLeft != isNativelyRightToLeft, !Shaper.bidirectionalScripts.contains(plan.script) else { return }
        buffer.reverseGraphemes()
        buffer.isRightToLeft.toggle()
    }

    static func isRightToLeft(script: UInt32) -> Bool { rightToLeftScripts.contains(script) }

    private static let rightToLeftScripts: Set<UInt32> = [
        tag("Arab"), tag("Hebr"), tag("Syrc"), tag("Thaa"), tag("Cprt"), tag("Khar"), tag("Phnx"), tag("Nkoo"), tag("Lydi"), tag("Avst"),
        tag("Armi"), tag("Phli"), tag("Prti"), tag("Sarb"), tag("Orkh"), tag("Samr"), tag("Mand"), tag("Merc"), tag("Mero"), tag("Mani"),
        tag("Mend"), tag("Nbat"), tag("Narb"), tag("Palm"), tag("Phlp"), tag("Hatr"), tag("Adlm"), tag("Rohg"), tag("Sogo"), tag("Sogd"),
        tag("Elym"), tag("Chrs"), tag("Yezi"), tag("Ougr"), tag("Gara"), tag("Sidt")
    ]
    /// 古匈牙利、古意大利、卢恩、提非纳：两个方向都有人写，不翻
    private static let bidirectionalScripts: Set<UInt32> = [tag("Hung"), tag("Ital"), tag("Runr"), tag("Tfng")]

    /// 从右往左时括号等要换成镜像的那个；字体没有就让 rtlm 特性去管
    private func mirror() {
        for i in 0..<buffer.count {
            let character = buffer.info[i].codepoint
            let mirrored = ICU.mirror(character)
            if mirrored != character, font.glyph(mirrored) != 0 {
                buffer.info[i].codepoint = mirrored
            } else {
                buffer.info[i].mask |= plan.mirrorMask
            }
        }
    }

    private func setUpMasks() {
        setUpFractions()
        plan.shaper.setUpMasks(buffer, plan: plan)
        guard plan.halfWidthMask != 0, !halfWidthClusters.isEmpty else { return }
        for i in 0..<buffer.count {
            let cluster = buffer.info[i].cluster
            if halfWidthClusters.contains(where: { $0.contains(cluster) }) { buffer.info[i].mask |= plan.halfWidthMask }
        }
    }

    /// 数字 + U+2044 + 数字自动排成分数
    private func setUpFractions() {
        let masks = plan.fractionMasks
        guard masks.fraction != 0 || masks.numerator != 0 && masks.denominator != 0 else { return }
        let numerator = masks.numerator | masks.fraction, denominator = masks.denominator | masks.fraction
        let before = buffer.isRightToLeft ? denominator : numerator, after = buffer.isRightToLeft ? numerator : denominator
        func isDigit(_ i: Int) -> Bool { buffer.info[i].category == GeneralCategory.decimalNumber }
        var i = 0
        while i < buffer.count {
            if buffer.info[i].codepoint == 0x2044 {
                var start = i, end = i + 1
                while start > 0, isDigit(start - 1) { start -= 1 }
                while end < buffer.count, isDigit(end) { end += 1 }
                if start < i && end > i + 1 {
                    buffer.markUnsafeToBreak(start, end)
                    for j in start..<i { buffer.info[j].mask |= before }
                    buffer.info[i].mask |= masks.fraction
                    for j in (i + 1)..<end { buffer.info[j].mask |= after }
                    i = end - 1
                }
            }
            i += 1
        }
    }

    // MARK: 替换

    private func substitute() {
        let definitions = font.program.definitions
        for i in 0..<buffer.count {
            buffer.info[i].ligatureProperties = 0
            if definitions.hasGlyphClasses {
                buffer.info[i].glyphProperties = definitions.properties(of: buffer.info[i].codepoint)
            } else {
                buffer.info[i].glyphProperties = 0
                let isMark = buffer.info[i].category == GeneralCategory.nonspacingMark && !buffer.info[i].isDefaultIgnorable
                buffer.info[i].glyphProperties = isMark ? GlyphBits.mark : GlyphBits.base
            }
        }
        if let metamorphosis = font.program.metamorphosis {
            metamorphosis.apply(to: buffer, definitions: definitions, chainFlags: plan.metamorphosisFlags)
        } else if plan.map.stages[0].contains(where: { !$0.isEmpty }) {
            let stages = plan.map.stages[0], context = LookupContext(table: font.program.substitution, font: font, buffer: buffer)
            // 要拉长的线刚拆成几截就得记下来，后面的特性还会拆别的字
            let firstStages = plan.shaper == .arabic ? plan.map.feature(tag("stch")).map { $0.stages[0] + 1 } ?? 0 : 0
            context.run(stages[..<firstStages])
            if firstStages > 0 { ArabicShaping.recordStretching(buffer) }
            context.run(stages[firstStages...])
        }
    }

    private func removeDeletedGlyphs() { buffer.deleteGlyphsInPlace { $0.isAATDeleted } }

    // MARK: 定位

    private func position(usesFallbackSpaces: Bool) {
        buffer.clearPositions()
        for i in 0..<buffer.count { buffer.positions[i].xAdvance = font.advance(buffer.info[i].codepoint) }
        if usesFallbackSpaces { widenFallbackSpaces() }
        // 记号没有自己的位置：不占宽度，从左往右时要挂到前一个字形上面
        let shiftsMarks = plan.shiftsZeroedMarks && !buffer.isRightToLeft
        if plan.markWidths == .zeroedEarly { zeroMarkWidths(shiftsMarks: shiftsMarks) }

        if plan.usesPositioning {
            LookupContext(table: font.program.positioning, font: font, buffer: buffer).run(plan.map.stages[1][...])
        } else if plan.usesExtendedKerning {
            applyKerning(font.program.extendedKerning)
        }
        if plan.usesKerning { applyKerning(font.program.kerning) }
        applyTracking()
        if plan.markWidths == .zeroedLate { zeroMarkWidths(shiftsMarks: shiftsMarks) }

        for i in 0..<buffer.count {
            if buffer.info[i].isDefaultIgnorable {
                buffer.positions[i].xAdvance = 0
                buffer.positions[i].xOffset = 0
            }
            if buffer.info[i].isAATDeleted {
                buffer.positions[i].xAdvance = 0
                buffer.positions[i].xOffset = 0
                buffer.positions[i].yOffset = 0
            }
        }
        Attachment.finishOffsets(buffer)
        if plan.positionsMarksByFallback { MarkPositioning(buffer: buffer, font: font, shiftsZeroedMarks: shiftsMarks).run() }
    }

    private func zeroMarkWidths(shiftsMarks: Bool) {
        for i in 0..<buffer.count where buffer.info[i].isMarkGlyph {
            if shiftsMarks { buffer.positions[i].xOffset &-= buffer.positions[i].xAdvance }
            buffer.positions[i].xAdvance = 0
        }
    }

    private func applyTracking() {
        guard plan.usesTracking, let tracking = font.program.tracking else { return }
        let extra = font.scaleRounded(tracking.value(pointSize: Float(font.specifiedSize)))
        forEachGrapheme { start, _ in buffer.positions[start].xAdvance &+= extra }
    }

    private func applyKerning(_ kerning: AppleKerning?) {
        guard let kerning else { return }
        let context = LookupContext(table: font.program.positioning, font: font, buffer: buffer)
        kerning.apply(to: buffer, font: font, kernMask: plan.kernMask, context: context)
    }

    private func widenFallbackSpaces() {
        for i in 0..<buffer.count where buffer.info[i].category == GeneralCategory.spaceSeparator && !buffer.info[i].isLigated {
            guard let kind = SpaceFallback(rawValue: UInt8(buffer.info[i].unicodeProperties >> 8)) else { continue }
            buffer.positions[i].xAdvance = kind.advance(font, natural: buffer.positions[i].xAdvance)
        }
    }

    // MARK: 收尾

    private func hideIgnorables() {
        guard (0..<buffer.count).contains(where: { buffer.info[$0].isDefaultIgnorable }) else { return }
        let space = font.glyph(0x20)
        if space == 0 { return buffer.deleteGlyphsInPlace { $0.isDefaultIgnorable } }
        for i in 0..<buffer.count where buffer.info[i].isDefaultIgnorable { buffer.info[i].codepoint = space }
    }

    /// 一个簇里有一个字形不能断，整个簇都不能断
    private func spreadFlagsOverClusters() {
        var start = 0
        while start < buffer.count {
            var end = start + 1, flags = buffer.info[start].mask
            while end < buffer.count, buffer.info[end].cluster == buffer.info[start].cluster {
                flags |= buffer.info[end].mask
                end += 1
            }
            for i in start..<end { buffer.info[i].mask = flags & GlyphFlag.unsafeToBreak }
            start = end
        }
    }
}
