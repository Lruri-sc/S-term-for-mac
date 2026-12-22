enum ThaiShaping {
    static func preprocess(_ buffer: ShapingBuffer, _ font: ShapingFont, usesFallbackForms: Bool) {
        // SARA AM 拆成 NIKHAHIT + SARA AA，NIKHAHIT 要挪到上方记号之前
        if (0..<buffer.count).contains(where: { buffer.info[$0].codepoint & ~0x80 == 0x0E33 }) { splitSaraAm(buffer) }
        if usesFallbackForms { applyPrivateForms(buffer, font) }
    }

    private static func isAboveBaseMark(_ character: UInt32) -> Bool {
        switch character & ~0x80 {
        case 0x0E34...0x0E37, 0x0E47...0x0E4E, 0x0E31, 0x0E3B: return true
        default: return false
        }
    }

    private static func splitSaraAm(_ buffer: ShapingBuffer) {
        buffer.clearOutput()
        while buffer.index < buffer.count {
            let character = buffer.current.codepoint
            guard character & ~0x80 == 0x0E33 else {
                buffer.nextGlyph()
                continue
            }
            buffer.outputGlyph(character - 0x0E33 + 0x0E4D)
            buffer.out[buffer.outCount - 1].unicodeProperties |= UnicodeBits.continuation
            buffer.replaceGlyph(character - 1)
            let end = buffer.outCount
            buffer.out[end - 2].category = GeneralCategory.nonspacingMark
            var start = end - 2
            while start > 0, isAboveBaseMark(buffer.out[start - 1].codepoint) { start -= 1 }
            if start + 2 < end {
                buffer.mergeOutClusters(start, end)
                let nikhahit = buffer.out[end - 2]
                for i in stride(from: end - 2, to: start, by: -1) { buffer.out[i] = buffer.out[i - 1] }
                buffer.out[start] = nikhahit
            }
            if start > 0 { buffer.mergeOutClusters(start - 1, end) }
        }
        buffer.sync()
    }

    // 字体没有泰文 GSUB 时，靠私用区里几套移过位的声调字形避免撞在一起
    private enum Action { case none, shiftDown, shiftLeft, shiftDownLeft, removeDescender }

    /// (Windows 私用码, Mac 私用码)
    private static let forms: [Action: [UInt32: (UInt32, UInt32)]] = [
        .shiftDown: [
            0x0E48: (0xF70A, 0xF88B), 0x0E49: (0xF70B, 0xF88E), 0x0E4A: (0xF70C, 0xF891), 0x0E4B: (0xF70D, 0xF894),
            0x0E4C: (0xF70E, 0xF897), 0x0E38: (0xF718, 0xF89B), 0x0E39: (0xF719, 0xF89C), 0x0E3A: (0xF71A, 0xF89D)],
        .shiftDownLeft: [
            0x0E48: (0xF705, 0xF88C), 0x0E49: (0xF706, 0xF88F), 0x0E4A: (0xF707, 0xF892), 0x0E4B: (0xF708, 0xF895), 0x0E4C: (0xF709, 0xF898)],
        .shiftLeft: [
            0x0E48: (0xF713, 0xF88A), 0x0E49: (0xF714, 0xF88D), 0x0E4A: (0xF715, 0xF890), 0x0E4B: (0xF716, 0xF893), 0x0E4C: (0xF717, 0xF896),
            0x0E31: (0xF710, 0xF884), 0x0E34: (0xF701, 0xF885), 0x0E35: (0xF702, 0xF886), 0x0E36: (0xF703, 0xF887), 0x0E37: (0xF704, 0xF888),
            0x0E47: (0xF712, 0xF889), 0x0E4D: (0xF711, 0xF899)],
        .removeDescender: [0x0E0D: (0xF70F, 0xF89A), 0x0E10: (0xF700, 0xF89E)]
    ]

    private enum Mark: Int { case above, below, tone }

    private static func mark(_ character: UInt32) -> Mark? {
        switch character {
        case 0x0E31, 0x0E34...0x0E37, 0x0E47, 0x0E4D...0x0E4E: return .above
        case 0x0E38...0x0E3A: return .below
        case 0x0E48...0x0E4C: return .tone
        default: return nil
        }
    }

    /// [上方状态][记号] → (动作, 下一状态)
    private static let aboveMachine: [[(Action, Int)]] = [
        [(.none, 3), (.none, 0), (.shiftDown, 3)],
        [(.shiftLeft, 2), (.none, 1), (.shiftDownLeft, 2)],
        [(.none, 3), (.none, 2), (.shiftLeft, 3)],
        [(.none, 3), (.none, 3), (.none, 3)]
    ]
    private static let belowMachine: [[(Action, Int)]] = [
        [(.none, 0), (.none, 2), (.none, 0)],
        [(.none, 1), (.removeDescender, 2), (.none, 1)],
        [(.none, 2), (.shiftDown, 2), (.none, 2)]
    ]

    private static func applyPrivateForms(_ buffer: ShapingBuffer, _ font: ShapingFont) {
        var above = 3, below = 2, base = 0
        for i in 0..<buffer.count {
            let character = buffer.info[i].codepoint
            guard let mark = mark(character) else {
                switch character {
                case 0x0E1B, 0x0E1D, 0x0E1F: (above, below) = (1, 0)
                case 0x0E0D, 0x0E10: (above, below) = (0, 1)
                case 0x0E0E, 0x0E0F: (above, below) = (0, 2)
                case 0x0E01...0x0E2E: (above, below) = (0, 0)
                default: (above, below) = (3, 2)
                }
                base = i
                continue
            }
            let aboveEdge = aboveMachine[above][mark.rawValue], belowEdge = belowMachine[below][mark.rawValue]
            above = aboveEdge.1
            below = belowEdge.1
            let action = aboveEdge.0 != .none ? aboveEdge.0 : belowEdge.0
            buffer.markUnsafeToBreak(base, i)
            let target = action == .removeDescender ? base : i
            guard let form = forms[action]?[buffer.info[target].codepoint] else { continue }
            if font.glyph(form.0) != 0 {
                buffer.info[target].codepoint = form.0
            } else if font.glyph(form.1) != 0 {
                buffer.info[target].codepoint = form.1
            }
        }
    }
}
