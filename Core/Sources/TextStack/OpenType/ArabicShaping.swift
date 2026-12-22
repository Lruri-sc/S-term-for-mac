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
}
