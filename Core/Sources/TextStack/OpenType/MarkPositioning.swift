/// 字体没有给记号锚点时，按墨迹外框把记号摆到基字上下（对应 hb-ot-shape-fallback）
struct MarkPositioning {
    let buffer: ShapingBuffer
    let font: ShapingFont
    let shiftsZeroedMarks: Bool

    // MARK: 按"该摆在哪儿"给记号重新分类

    private static let left: UInt8 = 200, attachedBelow: UInt8 = 202, attachedAbove: UInt8 = 214, attachedAboveRight: UInt8 = 216
    private static let belowLeft: UInt8 = 218, below: UInt8 = 220, belowRight: UInt8 = 222
    private static let aboveLeft: UInt8 = 228, above: UInt8 = 230, aboveRight: UInt8 = 232, doubleBelow: UInt8 = 233, doubleAbove: UInt8 = 234

    /// 键是修正过的组合类
    private static let categories: [UInt8: UInt8] = {
        let byStandardClass: [(classes: [UInt8], target: UInt8)] = [
            ([10, 11, 12, 13, 14, 15, 16, 17, 18, 20, 22], below), ([23], attachedAbove), ([24], aboveRight), ([25, 19], aboveLeft), ([26], above),
            ([27, 28, 30, 31, 33, 34, 35, 36], above), ([29, 32], below),
            ([103], belowRight), ([107], aboveRight), ([118], below), ([122], above),
            ([129, 132], below), ([130], above)
        ]
        var result: [UInt8: UInt8] = [:]
        for (classes, target) in byStandardClass {
            for standard in classes { result[CharacterTraits.modifiedClasses[standard] ?? standard] = target }
        }
        return result
    }()

    static func recategorize(_ buffer: ShapingBuffer) {
        for i in 0..<buffer.count where buffer.info[i].category == GeneralCategory.nonspacingMark {
            buffer.info[i].combiningClass = category(buffer.info[i].codepoint, buffer.info[i].combiningClass)
        }
    }

    private static func category(_ character: UInt32, _ combiningClass: UInt8) -> UInt8 {
        if combiningClass >= 200 { return combiningClass }
        // 泰文、老挝文的元音符组合类都是 0，只能逐个认
        switch character {
        case 0x0E31, 0x0E34...0x0E37, 0x0E47, 0x0E4C...0x0E4E: if combiningClass == 0 { return aboveRight }
        case 0x0EB1, 0x0EB4...0x0EB7, 0x0EBB, 0x0ECC, 0x0ECD: if combiningClass == 0 { return above }
        case 0x0EBC: if combiningClass == 0 { return below }
        case 0x0E3A: if combiningClass != 0 { return belowRight }
        default: break
        }
        return categories[combiningClass] ?? combiningClass
    }

    // MARK: 摆放

    func run() {
        var start = 0
        for i in 1..<max(buffer.count, 1) where !isAttachment(i) {
            positionCluster(start, i)
            start = i
        }
        positionCluster(start, buffer.count)
    }

    private func isAttachment(_ i: Int) -> Bool {
        let glyph = buffer.info[i]
        return glyph.isUnicodeMark || glyph.isHidden || glyph.isDefaultIgnorable
    }

    private func positionCluster(_ start: Int, _ end: Int) {
        guard end - start >= 2 else { return }
        var i = start
        while i < end {
            if !buffer.info[i].isUnicodeMark {
                var j = i + 1
                while j < end, isAttachment(j) { j += 1 }
                positionAround(base: i, end: j)
                i = j - 1
            }
            i += 1
        }
    }

    private func positionAround(base: Int, end: Int) {
        buffer.markUnsafeToBreak(base, end)
        guard var baseExtents = font.extents(buffer.info[base].codepoint) else {
            for i in (base + 1)..<max(end, base + 1) where buffer.info[i].category == GeneralCategory.nonspacingMark {
                if shiftsZeroedMarks { buffer.positions[i].xOffset &-= buffer.positions[i].xAdvance }
                buffer.positions[i].xAdvance = 0
            }
            return
        }
        baseExtents.yBearing &+= buffer.positions[base].yOffset
        // 横向按前进量而不是墨迹居中，对空格这种没有墨迹的字也成立
        baseExtents.xBearing = 0
        baseExtents.width = font.advance(buffer.info[base].codepoint)

        let ligature = buffer.info[base].ligatureID, componentCount = Int32(buffer.info[base].ligatureComponentCount)
        var xOffset: Int32 = buffer.isRightToLeft ? 0 : 0 &- buffer.positions[base].xAdvance
        var component = baseExtents, cluster = baseExtents
        var lastComponent: Int32 = -1, lastClass: UInt8 = 255
        for i in (base + 1)..<max(end, base + 1) {
            let combiningClass = buffer.info[i].combiningClass
            guard combiningClass != 0 else {
                xOffset &+= buffer.isRightToLeft ? buffer.positions[i].xAdvance : 0 &- buffer.positions[i].xAdvance
                continue
            }
            if componentCount > 1 {
                var own = Int32(buffer.info[i].ligatureComponent) - 1
                if ligature == 0 || ligature != buffer.info[i].ligatureID || own >= componentCount { own = componentCount - 1 }
                if lastComponent != own {
                    lastComponent = own
                    lastClass = 255
                    component = baseExtents
                    let slot = buffer.isRightToLeft ? componentCount - 1 - own : own
                    component.xBearing &+= slot &* component.width / componentCount
                    component.width /= componentCount
                }
            }
            if lastClass != combiningClass {
                lastClass = combiningClass
                cluster = component
            }
            place(i, on: &cluster, combiningClass)
            buffer.positions[i].xAdvance = 0
            buffer.positions[i].xOffset &+= xOffset
        }
    }

    private func place(_ i: Int, on base: inout GlyphExtents, _ combiningClass: UInt8) {
        guard let mark = font.extents(buffer.info[i].codepoint) else { return }
        let gap = font.scale / 16
        let position: Int32
        switch combiningClass {
        case MarkPositioning.doubleBelow, MarkPositioning.doubleAbove:
            position = base.xBearing &+ (buffer.isRightToLeft ? 0 : base.width) &- mark.width / 2 &- mark.xBearing
        case MarkPositioning.left, MarkPositioning.belowLeft, MarkPositioning.aboveLeft:
            position = base.xBearing &- mark.xBearing
        case MarkPositioning.attachedAboveRight, MarkPositioning.belowRight, MarkPositioning.aboveRight:
            position = base.xBearing &+ base.width &- mark.width &- mark.xBearing
        default:
            position = base.xBearing &+ (base.width &- mark.width) / 2 &- mark.xBearing
        }
        buffer.positions[i].xOffset = position

        var y: Int32 = 0
        switch combiningClass {
        case MarkPositioning.doubleBelow, MarkPositioning.belowLeft, MarkPositioning.below, MarkPositioning.belowRight,
             MarkPositioning.left, MarkPositioning.attachedBelow:
            if combiningClass > MarkPositioning.attachedBelow { base.height &-= gap }
            y = base.yBearing &+ base.height &- mark.yBearing
            // 下方的记号绝不往上挪
            if (gap > 0) == (y > 0) {
                base.height &-= y
                y = 0
            }
            base.height &+= mark.height
        case MarkPositioning.doubleAbove, MarkPositioning.aboveLeft, MarkPositioning.above, MarkPositioning.aboveRight,
             MarkPositioning.attachedAbove, MarkPositioning.attachedAboveRight:
            if combiningClass > MarkPositioning.attachedAboveRight {
                base.yBearing &+= gap
                base.height &-= gap
            }
            y = base.yBearing &- (mark.yBearing &+ mark.height)
            // 上方的记号要往下挪时只挪一半
            if (gap > 0) != (y > 0) {
                let correction = (0 &- y) / 2
                base.yBearing &+= correction
                base.height &-= correction
                y &+= correction
            }
            base.yBearing &-= mark.height
            base.height &+= mark.height
        default:
            break
        }
        buffer.positions[i].yOffset = y
    }
}
