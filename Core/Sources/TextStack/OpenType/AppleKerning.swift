/// kern（OpenType 旧式与苹果式）和 kerx：GPOS 之外的字距与记号附着
final class AppleKerning {
    private struct Subtable {
        let format: Int
        let isVertical: Bool, isCrossStream: Bool, isVariation: Bool, isBackwards: Bool
        /// 从子表头开始
        let data: FontData
        let headerSize: Int
        let machine: AppleStateTable?
        let left: AppleLookup?
        let right: AppleLookup?
    }

    private let isExtended: Bool
    private let subtables: [Subtable]
    private let anchors: FontData
    private let anchorLookup: AppleLookup

    /// 有状态机子表时，记号的宽度由它负责，不能再清零
    let hasStateMachine: Bool
    let hasCrossStream: Bool

    init?(kerx: FontData, anchors: FontData, glyphCount: Int) {
        guard kerx.u16(0) >= 2 else { return nil }
        var start = 8, subtables: [Subtable] = []
        for _ in 0..<kerx.u32(4) {
            // 坏字体写的张数不可信，到表尾为止
            guard start + 12 <= kerx.count else { break }
            let length = kerx.u32(start), coverage = kerx.u32(start + 4), format = coverage & 0xFF
            let data = kerx.from(start, length: length)
            start += max(length, 12)
            subtables.append(Subtable(
                format: format, isVertical: coverage & 0x80000000 != 0, isCrossStream: coverage & 0x40000000 != 0,
                isVariation: coverage & 0x20000000 != 0, isBackwards: coverage & 0x10000000 != 0, data: data, headerSize: 12,
                machine: format == 1 || format == 4 ? AppleStateTable(data.from(12), isExtended: true, entryDataSize: 2, glyphCount: glyphCount) : nil,
                left: format == 2 ? AppleLookup(data.table32(16), glyphCount: glyphCount) : nil,
                right: format == 2 ? AppleLookup(data.table32(20), glyphCount: glyphCount) : nil))
        }
        self.subtables = subtables
        isExtended = true
        self.anchors = anchors
        anchorLookup = AppleLookup(anchors.table32(4), glyphCount: glyphCount)
        hasStateMachine = subtables.contains { $0.format == 1 }
        hasCrossStream = subtables.contains { $0.isCrossStream }
    }

    init?(kern: FontData, glyphCount: Int) {
        guard kern.count >= 4 else { return nil }
        let isApple = kern.u16(0) == 1
        let count = isApple ? kern.u32(4) : kern.u16(2)
        guard count > 0 else { return nil }
        let headerSize = isApple ? 8 : 6
        var start = isApple ? 8 : 4, subtables: [Subtable] = []
        for i in 0..<count {
            guard start + headerSize <= kern.count else { break }
            let length = isApple ? kern.u32(start) : kern.u16(start + 2)
            let coverage = isApple ? kern.u8(start + 4) : kern.u8(start + 5)
            let format = isApple ? kern.u8(start + 5) : kern.u8(start + 4)
            // 最后一张子表的长度字段常常是错的（超过 64 KB 溢出），直接用到表尾
            let data = i == count - 1 ? kern.from(start) : kern.from(start, length: length)
            start += max(length, headerSize)
            subtables.append(Subtable(
                format: format, isVertical: isApple ? coverage & 0x80 != 0 : coverage & 0x01 == 0,
                isCrossStream: coverage & (isApple ? 0x40 : 0x04) != 0, isVariation: isApple && coverage & 0x20 != 0, isBackwards: false,
                data: data, headerSize: headerSize,
                machine: format == 1 ? AppleStateTable(data.from(headerSize), isExtended: false, entryDataSize: 0, glyphCount: glyphCount) : nil,
                left: nil, right: nil))
        }
        self.subtables = subtables
        isExtended = false
        anchors = .empty
        anchorLookup = AppleLookup(.empty, glyphCount: 0)
        hasStateMachine = subtables.contains { $0.format == 1 }
        hasCrossStream = subtables.contains { $0.isCrossStream }
    }

    // MARK: 应用

    func apply(to buffer: ShapingBuffer, font: ShapingFont, kernMask: UInt32, context: LookupContext) {
        var hasChainedAll = false
        for subtable in subtables where !subtable.isVertical && (isExtended || !subtable.isVariation) {
            if subtable.isCrossStream, !hasChainedAll {
                // 上下移动会一路传下去，先把所有字形首尾相连
                hasChainedAll = true
                for i in 0..<buffer.count {
                    buffer.positions[i].attachType = AttachType.cursive
                    buffer.positions[i].attachChain = buffer.isRightToLeft ? 1 : -1
                }
            }
            let needsReverse = subtable.isBackwards != buffer.isRightToLeft
            if needsReverse { buffer.reverse() }
            switch subtable.format {
            case 1: kernWithMachine(subtable, buffer, font, kernMask)
            case 4: attachWithMachine(subtable, buffer, font)
            default:
                if !subtable.isBackwards { kernPairs(subtable, buffer, font, kernMask, context) }
            }
            if needsReverse { buffer.reverse() }
        }
    }

    private func kernPairs(_ subtable: Subtable, _ buffer: ShapingBuffer, _ font: ShapingFont, _ kernMask: UInt32, _ context: LookupContext) {
        context.lookupMask = kernMask
        context.lookupProperties = LookupFlag.ignoreMarks
        context.autoZWJ = true
        var index = 0
        while index < buffer.count {
            guard buffer.info[index].mask & kernMask != 0 else {
                index += 1
                continue
            }
            var iterator = context.inputIterator(from: index)
            guard context.advance(&iterator, nil, 0) else {
                index += 1
                continue
            }
            let next = iterator.index
            let units = kerning(subtable, buffer.info[index].codepoint, buffer.info[next].codepoint)
            if units != 0 {
                let kern = font.scale(units)
                if subtable.isCrossStream {
                    buffer.positions[next].yOffset = kern
                } else {
                    // 两边各分一半，光标和下划线的位置更自然
                    let first = kern >> 1, second = kern &- first
                    buffer.positions[index].xAdvance &+= first
                    buffer.positions[next].xAdvance &+= second
                    buffer.positions[next].xOffset &+= second
                }
                buffer.markUnsafeToBreak(index, next + 1)
            }
            index = next
        }
    }

    private func kerning(_ subtable: Subtable, _ left: UInt32, _ right: UInt32) -> Int {
        let data = subtable.data, header = subtable.headerSize
        switch subtable.format {
        case 0:
            let count = isExtended ? data.u32(header) : data.u16(header)
            let pairs = header + (isExtended ? 16 : 8)
            let wanted = Int(left) << 16 | Int(right)
            var low = 0, high = count - 1
            while low <= high {
                let middle = (low + high) >> 1, record = pairs + middle * 6
                let candidate = data.u32(record)
                if wanted < candidate { high = middle - 1 } else if wanted > candidate { low = middle + 1 } else { return data.i16(record + 4) }
            }
            return 0
        case 2:
            // 类别表里没列到的字形（包括删掉的 0xFFFF）不参与，不能当成 0 类
            if isExtended {
                guard let row = subtable.left?.value(left), let column = subtable.right?.value(right) else { return 0 }
                return data.i16(data.u32(header + 12) + (row + column) * 2)
            }
            // 旧格式的类别值本身就是字节偏移
            func offset(_ table: FontData, _ glyph: UInt32) -> Int? {
                let index = Int(glyph) - table.u16(0)
                return index >= 0 && index < table.u16(2) ? table.u16(4 + index * 2) : nil
            }
            guard let row = offset(data.table16(header + 2), left), let column = offset(data.table16(header + 4), right) else { return 0 }
            return row + column < data.u16(header + 6) ? 0 : data.i16(row + column)
        case 3:
            let glyphCount = data.u16(header), valueCount = data.u8(header + 2)
            let leftClassCount = data.u8(header + 3), rightClassCount = data.u8(header + 4)
            guard Int(left) < glyphCount, Int(right) < glyphCount else { return 0 }
            let values = header + 6, leftClasses = values + valueCount * 2, rightClasses = leftClasses + glyphCount
            let leftClass = data.u8(leftClasses + Int(left)), rightClass = data.u8(rightClasses + Int(right))
            guard leftClass < leftClassCount, rightClass < rightClassCount else { return 0 }
            let index = data.u8(rightClasses + glyphCount + leftClass * rightClassCount + rightClass)
            return index < valueCount ? data.i16(values + index * 2) : 0
        default:
            return 0
        }
    }

    // MARK: 状态机字距

    private func kernWithMachine(_ subtable: Subtable, _ buffer: ShapingBuffer, _ font: ShapingFont, _ kernMask: UInt32) {
        guard let machine = subtable.machine else { return }
        let table = machine.data
        let actions = isExtended ? table.u32(16) : table.u16(8)
        var stack: [Int] = []
        func action(_ entry: AppleStateTable.Entry) -> Int? {
            if isExtended {
                let index = machine.value(entry, 0)
                return index == 0xFFFF ? nil : actions + index * 2
            }
            let offset = entry.flags & 0x3FFF
            return offset == 0 ? nil : offset
        }
        machine.drive(buffer, isActionable: { action($0) != nil }, transition: { entry in
            if self.isExtended, entry.flags & 0x2000 != 0 { stack.removeAll(keepingCapacity: true) }
            if entry.flags & 0x8000 != 0 {
                if stack.count < 8 { stack.append(buffer.index) } else { stack.removeAll(keepingCapacity: true) }
            }
            guard var cursor = action(entry) else { return }
            var isLast = false
            while !isLast, let index = stack.popLast() {
                let raw = table.i16(cursor)
                cursor += 2
                guard index < buffer.count else { continue }
                isLast = raw & 1 != 0
                let value = raw & ~1
                let position = buffer.positions + index
                if subtable.isCrossStream {
                    if value == -0x8000 {
                        position.pointee.attachType = 0
                        position.pointee.attachChain = 0
                        position.pointee.yOffset = 0
                    } else if position.pointee.attachType != 0 {
                        position.pointee.yOffset &+= font.scale(value)
                    }
                } else if buffer.info[index].mask & kernMask != 0 {
                    position.pointee.xAdvance &+= font.scale(value)
                    position.pointee.xOffset &+= font.scale(value)
                }
            }
        })
    }

    // MARK: 状态机附着（kerx 格式 4）

    private func attachWithMachine(_ subtable: Subtable, _ buffer: ShapingBuffer, _ font: ShapingFont) {
        guard let machine = subtable.machine else { return }
        let table = machine.data
        let flags = table.u32(16), actions = flags & 0xFFFFFF
        // 系统字体只用到"按 ankr 锚点对齐"这一种
        guard flags >> 30 == 1 else { return }
        var mark = 0, hasMark = false
        machine.drive(buffer, isActionable: { machine.value($0, 0) != 0xFFFF }, transition: { entry in
            let action = machine.value(entry, 0)
            if hasMark, action != 0xFFFF, buffer.index < buffer.count {
                let record = actions + action * 4
                let target = anchor(buffer.info[mark].codepoint, table.u16(record))
                let own = anchor(buffer.info[buffer.index].codepoint, table.u16(record + 2))
                let position = buffer.positions + buffer.index
                position.pointee.xOffset = font.scale(target.x) &- font.scale(own.x)
                position.pointee.yOffset = font.scale(target.y) &- font.scale(own.y)
                position.pointee.attachType = AttachType.mark
                position.pointee.attachChain = Int16(clamping: mark - buffer.index)
            }
            if entry.flags & 0x8000 != 0 {
                hasMark = true
                mark = buffer.index
            }
        })
    }

    private func anchor(_ glyph: UInt32, _ index: Int) -> (x: Int, y: Int) {
        // 0 也是有效的位置：排在最前面的那组锚点
        guard let offset = anchorLookup.value(glyph) else { return (0, 0) }
        let points = anchors.from(anchors.u32(8) + offset)
        return index < points.u32(0) ? (points.i16(4 + index * 4), points.i16(6 + index * 4)) : (0, 0)
    }
}

/// trak：随字号变化的整体字距。系统字体小字号变松、大字号变紧就是它
final class Tracking {
    private let data: FontData

    init(_ data: FontData) { self.data = data }

    /// 某个 CSS 字号下每个字素要加的宽度，字体单位
    func value(pointSize: Float) -> Float {
        let horizontal = data.table16(6)
        let trackCount = horizontal.u16(0), sizeCount = horizontal.u16(2)
        // 正常字距是 0 号轨；只有一条轨时不管它标的是几
        guard sizeCount > 0, let track = trackCount == 1 ? 0 : (0..<trackCount).first(where: { horizontal.i32(8 + $0 * 8) == 0 }) else { return 0 }
        let values = data.from(horizontal.u16(8 + track * 8 + 6)), sizes = data.from(horizontal.u32(4))
        func size(_ i: Int) -> Float { Float(sizes.i32(i * 4)) / 65536 }
        func value(_ i: Int) -> Float { Float(values.i16(i * 2)) }
        guard let above = (0..<sizeCount).first(where: { size($0) >= pointSize }) else { return value(sizeCount - 1) }
        if above == 0 || size(above) == pointSize { return value(above) }
        return value(above - 1) + (pointSize - size(above - 1)) / (size(above) - size(above - 1)) * (value(above) - value(above - 1))
    }
}
