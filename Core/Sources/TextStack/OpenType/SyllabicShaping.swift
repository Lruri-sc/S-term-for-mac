import CoreText

/// 印度系、高棉、缅甸、爪哇等文种要按音节重排字形。这套规则很长，交给 CoreText 来做，这里只把结果换成缓冲区要的簇和位置。
/// 量过六十来种语言的词，字形和宽度都和 HarfBuzz 一样；不成词的乱码（记号堆在一起）有少数不同。
struct SyllabicShaping {
    let buffer: ShapingBuffer
    let font: ShapingFont
    let plan: ShapePlan

    private struct Glyph {
        var info: GlyphInfo
        var position: GlyphPosition
        /// 出自缓冲区里的第几个字
        var owner: Int
    }

    /// 字体里没有这个文种的字就不接手，让通用流程去报缺字。孤零零的记号要先垫好虚线圈，不然 CoreText 会用自己的规则垫
    func run() -> Bool {
        guard (0..<buffer.count).contains(where: {
            let character = buffer.info[$0].codepoint
            return font.glyph(character) != 0 && ICU.scriptTag(ICU.script(character)) == plan.script
        }), plan.shaper.insertDottedCircles(buffer, font) else { return false }

        // 从左往右的文种就算被强行倒过来排，音节里面也还是从左往右，只有音节的先后要倒过来
        let isTargetRightToLeft = buffer.isRightToLeft
        buffer.isRightToLeft = isTargetRightToLeft && Shaper.isRightToLeft(script: plan.script)
        let hasMarks = (0..<buffer.count).contains { buffer.info[$0].isUnicodeMark }
        var pieces = pieces().map { piece in
            var glyphs = shape(piece, hasMarks: hasMarks)
            mergeLigatedClusters(&glyphs, in: piece)
            groupClusters(&glyphs)
            markUnsafe(&glyphs, in: piece)
            return glyphs
        }
        if buffer.isRightToLeft { pieces.reverse() }
        var glyphs = Array(pieces.joined())
        if buffer.isRightToLeft != isTargetRightToLeft { glyphs = reversedClusters(glyphs) }
        buffer.isRightToLeft = isTargetRightToLeft
        buffer.replaceAll(glyphs.map { ($0.info, $0.position) })
        return true
    }

    private func reversedClusters(_ glyphs: [Glyph]) -> [Glyph] {
        var result: [Glyph] = [], end = glyphs.count
        while end > 0 {
            var start = end - 1
            while start > 0, glyphs[start - 1].info.cluster == glyphs[start].info.cluster { start -= 1 }
            result += glyphs[start..<end]
            end = start
        }
        return result
    }

    /// CoreText 排一段要花的时间按长度的平方涨，超过一万来个字干脆不排，所以太长的分几截排。
    /// 尽量在互不相连的字之间分；成堆的记号可能一整行都连着，那就不管了
    private func pieces() -> [Range<Int>] {
        var result: [Range<Int>] = [], start = 0
        for i in 1..<buffer.count where i - start >= 2048 && buffer.info[i].cluster != buffer.info[i - 1].cluster {
            guard i - start >= 4096 || !isJoined(i - 1, i) else { continue }
            result.append(start..<i)
            start = i
        }
        return result + [start..<buffer.count]
    }

    private func shape(_ piece: Range<Int>, hasMarks: Bool) -> [Glyph] {
        let space = font.glyph(0x20)
        var units: [UInt16] = [], owners: [Int] = [], hidden: [Glyph] = []
        for i in piece {
            var characters = [buffer.info[i].codepoint]
            if buffer.info[i].isDefaultIgnorable && font.glyph(characters[0]) == 0 {
                // 看不见的字（变体选择符等）字体里没有时，CoreText 会连前面的字一起判成缺字，所以不交给它
                var glyph = Glyph(info: buffer.info[i], position: GlyphPosition(), owner: i)
                glyph.info.codepoint = space
                hidden.append(glyph)
                continue
            }
            // HarfBuzz 总是先拆开，遇到带记号的文字才再合起来
            if plan.shaper == .universal, !hasMarks, let (first, second) = ICU.decompose(characters[0]), second != 0,
               font.glyph(first) != 0, font.glyph(second) != 0 { characters = [first, second] }
            for character in characters {
                let encoded = String(isControl(i) ? SyllabicShaping.controlStandIn : Unicode.Scalar(character) ?? "\u{FFFD}").utf16
                units += encoded
                owners += repeatElement(i, count: encoded.count)
            }
        }
        var glyphs = shape(units, owners: owners)
        for glyph in hidden {
            let index = buffer.isRightToLeft ? glyphs.firstIndex { $0.owner < glyph.owner } : (glyphs.lastIndex { $0.owner < glyph.owner }).map { $0 + 1 }
            glyphs.insert(glyph, at: index ?? (buffer.isRightToLeft ? glyphs.count : 0))
        }
        return glyphs
    }

    private func shape(_ units: [UInt16], owners: [Int]) -> [Glyph] {
        let string = units.withUnsafeBufferPointer { CFStringCreateWithCharacters(nil, $0.baseAddress, $0.count) }
        var attributes: [CFString: Any] = [kCTFontAttributeName: font.withoutFallback, kCTTrackingAttributeName: 0]
        if plan.disablesLigatures { attributes[kCTLigatureAttributeName] = 0 }
        // CoreText 会用旧式的 kern 表，HarfBuzz 给这些文种只认 GPOS 里的
        if !plan.hasPositioningKern { attributes[kCTKernAttributeName] = 0 }
        let options = [kCTTypesetterOptionForcedEmbeddingLevel: buffer.isRightToLeft ? 1 : 0] as CFDictionary
        guard let text = CFAttributedStringCreate(nil, string, attributes as CFDictionary),
              let typesetter = CTTypesetterCreateWithAttributedStringAndOptions(text, options) else { return [] }
        let line = CTTypesetterCreateLine(typesetter, CFRange(location: 0, length: 0))

        let space = font.glyph(0x20), circle = font.glyph(SyllabicShaping.dottedCircle)
        // HarfBuzz 的印度系音节规则比 CoreText 宽，该垫的虚线圈前面都垫好了，CoreText 多垫的不要；其余文种两边规则相同
        let dropsCircles = plan.shaper == .indic && circle != 0
        let name = CTFontCopyPostScriptName(font.ctFont)
        var glyphs: [Glyph] = [], pen: CGFloat = 0, leftover: Int32 = 0
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run), everything = CFRange(location: 0, length: 0)
            var ids = [CGGlyph](repeating: 0, count: count), indices = [CFIndex](repeating: 0, count: count)
            var points = [CGPoint](repeating: .zero, count: count), advances = [CGSize](repeating: .zero, count: count)
            CTRunGetGlyphs(run, everything, &ids)
            CTRunGetStringIndices(run, everything, &indices)
            CTRunGetPositions(run, everything, &points)
            CTRunGetAdvances(run, everything, &advances)
            var ownAdvances = advances
            CTFontGetAdvancesForGlyphs(font.ctFont, .horizontal, ids, &ownAdvances, count)
            let isMissing = isSubstituted(run, original: name)
            for i in 0..<count {
                defer { pen += advances[i].width }
                let owner = owners[indices[i]], character = buffer.info[owner].codepoint
                let adjustment = fixed16(Float(advances[i].width - ownAdvances[i].width))
                if dropsCircles, !isMissing, UInt32(ids[i]) == circle, character != SyllabicShaping.dottedCircle {
                    // 后面的记号叠在圈上时，它的宽度是从圈的宽度里扣的
                    leftover = adjustment
                    continue
                }
                var glyph = Glyph(info: buffer.info[owner], position: GlyphPosition(), owner: owner)
                if isMissing || isControl(owner) {
                    glyph.info.codepoint = isControl(owner) ? font.glyph(character) : 0
                    glyph.position.xAdvance = font.advance(glyph.info.codepoint)
                } else if ids[i] == 0xFFFF {
                    // CoreText 删掉的字形
                    glyph.info.codepoint = space
                } else {
                    glyph.info.codepoint = UInt32(ids[i])
                    // 只取 CoreText 调整了多少，底数用自己的：有 trak 表的字体两边的取整方式不同
                    glyph.position.xAdvance = font.advance(UInt32(ids[i])) &+ adjustment &+ leftover
                    glyph.position.xOffset = fixed16(Float(points[i].x - pen))
                    glyph.position.yOffset = fixed16(Float(points[i].y))
                }
                leftover = 0
                glyphs.append(glyph)
            }
        }
        return glyphs
    }

    private func isControl(_ i: Int) -> Bool { buffer.info[i].category == GeneralCategory.control }

    /// 缺字时 CoreText 会换字体，就算叫它不要换（单个地区指示符总是给 Apple Color Emoji）；别款字体的字形号在这里没有意义
    private func isSubstituted(_ run: CTRun, original: CFString) -> Bool {
        guard let used = (CTRunGetAttributes(run) as? [CFString: Any])?[kCTFontAttributeName] else { return false }
        return !CFEqual(CTFontCopyPostScriptName(used as! CTFont), original)
    }

    /// 没有自己字形的字是被连字吃掉了：它所在的整个簇（比如还带着元音符号）都归那个连字。
    /// 一般归前面的；音节打头的（移到后面去的 reph）归后面的
    private func mergeLigatedClusters(_ glyphs: inout [Glyph], in piece: Range<Int>) {
        let first = piece.lowerBound, end = piece.count
        var hasGlyph = [Bool](repeating: false, count: end)
        for glyph in glyphs { hasGlyph[glyph.owner - first] = true }
        let before = piece.map { buffer.info[$0].cluster }
        var clusters = before
        func merge(from start: Int, through member: Int) {
            var next = member
            while next < end, before[next] == before[member] { next += 1 }
            for k in start..<next { clusters[k] = clusters[start] }
        }
        for i in clusters.indices where !hasGlyph[i] {
            if i > 0 && isJoined(first + i - 1, first + i) {
                if clusters[i] != clusters[i - 1] { merge(from: i - 1, through: i) }
            } else if let next = (i..<end).first(where: { hasGlyph[$0] }) {
                merge(from: i, through: next)
            }
        }
        for i in glyphs.indices { glyphs[i].info.cluster = clusters[glyphs[i].owner - first] }
    }

    /// 重排之后字形和字的先后可能对不上，把交错的并成一簇，保证簇号单调
    private func groupClusters(_ glyphs: inout [Glyph]) {
        guard !glyphs.isEmpty else { return }
        // 从右往左时倒着看，规则就一样了
        let order = buffer.isRightToLeft ? Array(glyphs.indices.reversed()) : Array(glyphs.indices)
        var lowestAfter = [Int32](repeating: .max, count: order.count + 1)
        for k in order.indices.reversed() { lowestAfter[k] = min(lowestAfter[k + 1], glyphs[order[k]].info.cluster) }
        var highest = Int32.min, start = 0
        for k in order.indices {
            highest = max(highest, glyphs[order[k]].info.cluster)
            guard highest < lowestAfter[k + 1] else { continue }
            for member in order[start...k] { glyphs[member].info.cluster = lowestAfter[start] }
            start = k + 1
        }
    }

    /// 音节中间、连写的字母之间断开后字形会变；宁可多标，断行时重新整形就是了
    private func markUnsafe(_ glyphs: inout [Glyph], in piece: Range<Int>) {
        // 每个字所在的簇从哪个字开始
        var starts = Array(piece)
        for k in starts.indices.dropFirst() where buffer.info[piece.lowerBound + k].cluster == buffer.info[piece.lowerBound + k - 1].cluster { starts[k] = starts[k - 1] }
        for i in glyphs.indices {
            // 字形可能并进了前面的簇，一簇一簇往回找
            var first = starts[glyphs[i].owner - piece.lowerBound]
            while first > piece.lowerBound, buffer.info[first].cluster != glyphs[i].info.cluster { first = starts[first - 1 - piece.lowerBound] }
            glyphs[i].info.mask = first > piece.lowerBound && isJoined(first - 1, first) ? GlyphFlag.unsafeToBreak : 0
        }
    }

    private func isJoined(_ previous: Int, _ next: Int) -> Bool {
        let before = buffer.info[previous].codepoint, after = buffer.info[next].codepoint
        if buffer.info[next].isUnicodeMark || before == 0x200C || before == 0x200D || after == 0x200C || after == 0x200D { return true }
        if ICU.combiningClass(before) == SyllabicShaping.virama { return true }
        return ICU.property(before, UnicodeProperty.joiningType) != 0 && ICU.property(after, UnicodeProperty.joiningType) != 0
    }

    private static let virama: UInt8 = 9
    private static let dottedCircle: UInt32 = 0x25CC
    /// CoreText 会吞掉控制字符，换一个哪款字体都没有的字进去占位
    private static let controlStandIn: Unicode.Scalar = "\u{10FFFF}"
}
