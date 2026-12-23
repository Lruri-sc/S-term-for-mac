enum ArabicShaping {
    /// 连写类型，也是状态表的列号；transparent 不参与
    private enum Joining {
        static let none = 0, left = 1, right = 2, dual = 3, alaph = 4, dalathRish = 5, transparent = 6
    }

    private static func joiningType(_ character: UInt32) -> Int {
        switch ICU.property(character, UnicodeProperty.joiningGroup) {
        case 2: return Joining.alaph
        case 7: return Joining.dalathRish
        default: break
        }
        switch ICU.property(character, UnicodeProperty.joiningType) {
        case 1, 2: return Joining.dual
        case 3: return Joining.left
        case 4: return Joining.right
        case 5: return Joining.transparent
        default: return Joining.none
        }
    }

    private static let isolated: UInt8 = 0, final: UInt8 = 1, final2: UInt8 = 2, final3: UInt8 = 3, medial: UInt8 = 4, medial2: UInt8 = 5
    private static let initial: UInt8 = 6, none: UInt8 = 7

    /// [状态][连写类型] → (前一个字母改成什么, 当前字母是什么, 下一状态)
    private static let machine: [[(UInt8, UInt8, Int)]] = [
        [(none, none, 0), (none, isolated, 2), (none, isolated, 1), (none, isolated, 2), (none, isolated, 1), (none, isolated, 6)],
        [(none, none, 0), (none, isolated, 2), (none, isolated, 1), (none, isolated, 2), (none, final2, 5), (none, isolated, 6)],
        [(none, none, 0), (none, isolated, 2), (initial, final, 1), (initial, final, 3), (initial, final, 4), (initial, final, 6)],
        [(none, none, 0), (none, isolated, 2), (medial, final, 1), (medial, final, 3), (medial, final, 4), (medial, final, 6)],
        [(none, none, 0), (none, isolated, 2), (medial2, isolated, 1), (medial2, isolated, 2), (medial2, final2, 5), (medial2, isolated, 6)],
        [(none, none, 0), (none, isolated, 2), (isolated, isolated, 1), (isolated, isolated, 2), (isolated, final2, 5), (isolated, isolated, 6)],
        [(none, none, 0), (none, isolated, 2), (none, isolated, 1), (none, isolated, 2), (none, final3, 5), (none, isolated, 6)]
    ]

    static func setUpMasks(_ buffer: ShapingBuffer, _ plan: ShapePlan) {
        var state = 0, previous: Int?
        for character in buffer.precedingContext {
            let type = joiningType(character)
            if type == Joining.transparent { continue }
            state = machine[state][type].2
            break
        }
        for i in 0..<buffer.count {
            let type = joiningType(buffer.info[i].codepoint)
            if type == Joining.transparent {
                buffer.info[i].shaperMark = none
                continue
            }
            let edge = machine[state][type]
            if edge.0 != none, let previous {
                buffer.info[previous].shaperMark = edge.0
                buffer.markUnsafeToBreak(previous, i + 1)
            }
            buffer.info[i].shaperMark = edge.1
            previous = i
            state = edge.2
        }
        for character in buffer.followingContext {
            let type = joiningType(character)
            if type == Joining.transparent { continue }
            let edge = machine[state][type]
            if edge.0 != none, let previous {
                buffer.info[previous].shaperMark = edge.0
                buffer.markUnsafeToBreak(previous, buffer.count)
            }
            break
        }
        if plan.script == tag("Mong") {
            // 蒙古文变体选择符跟着前面的字母走
            for i in 1..<max(buffer.count, 1) {
                let character = buffer.info[i].codepoint
                if (0x180B...0x180D).contains(character) || character == 0x180F { buffer.info[i].shaperMark = buffer.info[i - 1].shaperMark }
            }
        }
        let masks = ScriptShaper.arabicForms.map { plan.map.oneMask($0) } + [0]
        for i in 0..<buffer.count { buffer.info[i].mask |= masks[Int(buffer.info[i].shaperMark)] }
    }

    /// 贴着字母走的几个小记号
    private static let modifierMarks: Set<UInt32> = [
        0x0654, 0x0655, 0x0658, 0x06DC, 0x06E3, 0x06E7, 0x06E8, 0x08CA, 0x08CB, 0x08CD, 0x08CE, 0x08CF, 0x08D3, 0x08F3
    ]

    /// 它们要排到同一侧其他记号的前面
    static func reorderMarks(_ buffer: ShapingBuffer, _ start: Int, _ end: Int) {
        var start = start, i = start
        for combiningClass in [UInt8(220), 230] {
            while i < end, buffer.info[i].combiningClass < combiningClass { i += 1 }
            if i == end { break }
            if buffer.info[i].combiningClass > combiningClass { continue }
            var j = i
            while j < end, buffer.info[j].combiningClass == combiningClass, modifierMarks.contains(buffer.info[j].codepoint) { j += 1 }
            if i == j { continue }
            buffer.mergeClusters(start, j)
            let moved = (i..<j).map { buffer.info[$0] }, shifted = (start..<i).map { buffer.info[$0] }
            for (offset, glyph) in (moved + shifted).enumerated() { buffer.info[start + offset] = glyph }
            // 换成比所有阿拉伯记号都小的类别，保证重排后仍然有序
            for k in start..<(start + moved.count) { buffer.info[k].combiningClass = combiningClass == 220 ? 25 : 26 }
            start += moved.count
            i = j
        }
    }

    // MARK: 拉伸

    /// 叙利亚文的缩写线之类：一个字拆成几截，双数的画一次，单数的重复到够长，整条盖在后面的词上
    private static let fixedPiece: UInt8 = 8, repeatingPiece: UInt8 = 9

    static func recordStretching(_ buffer: ShapingBuffer) {
        for i in 0..<buffer.count where buffer.info[i].isMultiplied {
            buffer.info[i].shaperMark = buffer.info[i].ligatureComponent % 2 == 0 ? fixedPiece : repeatingPiece
        }
    }

    /// 缓冲区已经是从左到右的视觉顺序
    static func stretch(_ buffer: ShapingBuffer, _ font: ShapingFont) {
        func isPiece(_ i: Int) -> Bool { buffer.info[i].shaperMark >= fixedPiece }
        guard (0..<buffer.count).contains(where: isPiece) else { return }
        // 被强行从左往右排时，词在线的另一边
        if !buffer.isRightToLeft { buffer.reverse() }
        defer { if !buffer.isRightToLeft { buffer.reverse() } }

        var result: [(GlyphInfo, GlyphPosition)] = [], end = buffer.count
        while end > 0 {
            guard isPiece(end - 1) else {
                end -= 1
                result.append((buffer.info[end], buffer.positions[end]))
                continue
            }
            var start = end, room = 0, repeatingWidth = 0, repeatingCount = 0
            while start > 0, isPiece(start - 1) {
                start -= 1
                let width = Int(font.advance(buffer.info[start].codepoint))
                if buffer.info[start].shaperMark == fixedPiece {
                    room -= width
                } else {
                    repeatingWidth += width
                    repeatingCount += 1
                }
            }
            var word = start
            while word > 0, !isPiece(word - 1), buffer.info[word - 1].isDefaultIgnorable || GeneralCategory.isPartOfWord(buffer.info[word - 1].category) {
                word -= 1
                room += Int(buffer.positions[word].xAdvance)
            }
            // 重复几遍放得下；还差一点的话多重复一遍，挤紧一些
            var copies = 0, overlap = 0
            if repeatingWidth > 0, room > repeatingWidth {
                copies = (room + repeatingWidth - 1) / repeatingWidth - 1
                let excess = (copies + 1) * repeatingWidth - room
                if excess > 0 { (overlap, room) = (excess / (copies * repeatingCount), 0) }
                if !buffer.hasRoom(for: result.count + copies * repeatingCount) { copies = 0 }
            }

            buffer.markUnsafeToBreak(word, end)
            var x = room / 2
            for piece in (start..<end).reversed() {
                let width = Int(font.advance(buffer.info[piece].codepoint))
                var position = buffer.positions[piece]
                position.xAdvance = 0
                for copy in 0...(buffer.info[piece].shaperMark == repeatingPiece ? copies : 0) {
                    let step = copy > 0 ? width - overlap : width
                    if buffer.isRightToLeft { x -= step }
                    position.xOffset = Int32(clamping: x)
                    if !buffer.isRightToLeft { x += step }
                    result.append((buffer.info[piece], position))
                }
            }
            end = start
        }
        buffer.replaceAll(result.reversed())
    }
}
