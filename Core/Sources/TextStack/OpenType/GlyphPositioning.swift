/// 附着方式：记号贴在基字上，或草书体首尾相接
enum AttachType {
    static let mark: UInt8 = 1
    static let cursive: UInt8 = 2
}

/// GPOS 各类子表
extension LookupContext {
    func position(_ subtable: LookupSubtable) -> Bool {
        let data = subtable.data
        switch subtable.type {
        case 1: return positionSingle(data)
        case 2: return positionPair(data)
        case 3: return positionCursive(data)
        case 4: return positionMarkToBase(data)
        case 5: return positionMarkToLigature(data)
        case 6: return positionMarkToMark(data)
        case 7: return applyContext(subtable)
        case 8: return applyChainContext(subtable)
        default: return false
        }
    }

    // MARK: 数值记录

    private func deviceDelta(_ owner: FontData, _ offset: Int) -> Float {
        let device = owner.table16(offset)
        // 只有可变字体的增量在这里有意义；按 ppem 微调的旧式设备表 Blink 不启用
        guard device.u16(4) == 0x8000 else { return 0 }
        return definitions.variationStore.delta(outer: device.u16(0), inner: device.u16(2), coordinates: font.coordinates)
    }

    private func applyValue(_ format: Int, _ owner: FontData, _ offset: Int, to position: inout GlyphPosition) -> Bool {
        guard format != 0 else { return false }
        var cursor = offset
        var isNonZero = false
        func next() -> Int {
            defer { cursor += 2 }
            let value = owner.i16(cursor)
            if value != 0 { isNonZero = true }
            return value
        }
        if format & 0x1 != 0 { position.xOffset &+= font.scale(next()) }
        if format & 0x2 != 0 { position.yOffset &+= font.scale(next()) }
        if format & 0x4 != 0 { position.xAdvance &+= font.scale(next()) }
        if format & 0x8 != 0 { cursor += 2 }   // 横排用不到竖向前进量
        guard format & 0xF0 != 0, font.hasNonZeroCoordinates else { return isNonZero }
        func nextDevice() -> Int32 {
            defer { cursor += 2 }
            if owner.u16(cursor) != 0 { isNonZero = true }
            return font.scaleRounded(deviceDelta(owner, cursor))
        }
        if format & 0x10 != 0 { position.xOffset &+= nextDevice() }
        if format & 0x20 != 0 { position.yOffset &+= nextDevice() }
        if format & 0x40 != 0 { position.xAdvance &+= nextDevice() }
        return isNonZero
    }

    private func positionSingle(_ data: FontData) -> Bool {
        let covered = coverageIndex(data.table16(2), buffer.info[buffer.index].codepoint)
        guard covered >= 0 else { return false }
        let format = data.u16(4)
        switch data.u16(0) {
        case 1:
            _ = applyValue(format, data, 6, to: &buffer.positions[buffer.index])
        case 2:
            guard covered < data.u16(6) else { return false }
            _ = applyValue(format, data, 8 + covered * format.nonzeroBitCount * 2, to: &buffer.positions[buffer.index])
        default:
            return false
        }
        buffer.index += 1
        return true
    }

    private func positionPair(_ data: FontData) -> Bool {
        let first = buffer.info[buffer.index].codepoint
        let covered = coverageIndex(data.table16(2), first)
        guard covered >= 0 else { return false }
        var iterator = inputIterator(from: buffer.index)
        guard advance(&iterator, nil, 0) else { return false }
        var second = iterator.index
        let secondGlyph = buffer.info[second].codepoint
        let format1 = data.u16(4), format2 = data.u16(6)
        let size1 = format1.nonzeroBitCount * 2, size2 = format2.nonzeroBitCount * 2
        let owner: FontData, valueOffset: Int
        switch data.u16(0) {
        case 1:
            let pairs = data.table16(10 + covered * 2)
            guard covered < data.u16(8), let record = LookupContext.pairRecord(pairs, secondGlyph, size: 2 + size1 + size2) else { return false }
            owner = pairs
            valueOffset = record + 2
        case 2:
            let class1 = glyphClass(data.table16(8), first), class2 = glyphClass(data.table16(10), secondGlyph)
            let class2Count = data.u16(14)
            guard class1 < data.u16(12), class2 < class2Count else { return false }
            owner = data
            valueOffset = 16 + (class1 * class2Count + class2) * (size1 + size2)
        default:
            return false
        }
        let movedFirst = applyValue(format1, owner, valueOffset, to: &buffer.positions[buffer.index])
        let movedSecond = applyValue(format2, owner, valueOffset + size1, to: &buffer.positions[second])
        if movedFirst || movedSecond { buffer.markUnsafeToBreak(buffer.index, second + 1) }
        if format2 != 0 {
            second += 1
            buffer.markUnsafeToBreak(buffer.index, second + 1)
        }
        buffer.index = second
        return true
    }

    private static func pairRecord(_ pairs: FontData, _ glyph: UInt32, size: Int) -> Int? {
        var low = 0, high = pairs.u16(0) - 1
        while low <= high {
            let middle = (low + high) >> 1, record = 2 + middle * size
            let candidate = UInt32(pairs.u16(record))
            if glyph < candidate { high = middle - 1 } else if glyph > candidate { low = middle + 1 } else { return record }
        }
        return nil
    }

    // MARK: 锚点

    private func anchor(_ data: FontData) -> (x: Float, y: Float) {
        var x = font.scaleFloat(Float(data.i16(2))), y = font.scaleFloat(Float(data.i16(4)))
        if data.u16(0) == 3, font.hasNonZeroCoordinates {
            x += Float(font.scaleRounded(deviceDelta(data, 6)))
            y += Float(font.scaleRounded(deviceDelta(data, 8)))
        }
        return (x, y)
    }

    private func positionCursive(_ data: FontData) -> Bool {
        let coverage = data.table16(2)
        let covered = coverageIndex(coverage, buffer.info[buffer.index].codepoint)
        guard data.u16(0) == 1, covered >= 0, covered < data.u16(4) else { return false }
        let entry = data.table16(6 + covered * 4)
        guard !entry.isEmpty else { return false }
        var iterator = inputIterator(from: buffer.index)
        guard retreat(&iterator, nil, 0) else { return false }
        let i = iterator.index, j = buffer.index
        let previous = coverageIndex(coverage, buffer.info[i].codepoint)
        guard previous >= 0, previous < data.u16(4) else { return false }
        let exit = data.table16(8 + previous * 4)
        guard !exit.isEmpty else { return false }

        buffer.markUnsafeToBreak(i, j + 1)
        let exitPoint = anchor(exit), entryPoint = anchor(entry)
        let positions = buffer.positions
        if buffer.isRightToLeft {
            let distance = saturated(exitPoint.x.rounded()) &+ positions[i].xOffset
            positions[i].xAdvance &-= distance
            positions[i].xOffset &-= distance
            positions[j].xAdvance = saturated(entryPoint.x.rounded()) &+ positions[j].xOffset
        } else {
            positions[i].xAdvance = saturated(exitPoint.x.rounded()) &+ positions[i].xOffset
            let distance = saturated(entryPoint.x.rounded()) &+ positions[j].xOffset
            positions[j].xAdvance &-= distance
            positions[j].xOffset &-= distance
        }

        var child = i, parent = j
        var yOffset = saturated((entryPoint.y - exitPoint.y).rounded())
        if lookupProperties & LookupFlag.rightToLeft == 0 {
            swap(&child, &parent)
            yOffset = 0 &- yOffset
        }
        reverseCursiveChain(from: child, stoppingAt: parent)
        positions[child].attachChain = Int16(clamping: parent - child)
        positions[child].attachType = AttachType.cursive
        positions[child].yOffset = yOffset
        if Int(positions[parent].attachChain) == child - parent {
            positions[parent].attachChain = 0
            positions[parent].yOffset = 0
        }
        buffer.index += 1
        return true
    }

    /// child 原来已经连着别人：把旧链整条掉头，让旧链也跟着挂到新的父字形上
    private func reverseCursiveChain(from child: Int, stoppingAt newParent: Int) {
        let positions = buffer.positions
        let chain = positions[child].attachChain, type = positions[child].attachType
        guard chain != 0, type & AttachType.cursive != 0 else { return }
        positions[child].attachChain = 0
        let next = child + Int(chain)
        guard next >= 0, next < buffer.count, next != newParent else { return }
        reverseCursiveChain(from: next, stoppingAt: newParent)
        positions[next].yOffset = 0 &- positions[child].yOffset
        positions[next].attachChain = -chain
        positions[next].attachType = type
    }

    /// 把当前记号的锚点对到目标字形的锚点上
    private func attachMark(_ marks: FontData, _ markIndex: Int, _ targets: FontData, row: Int, classCount: Int, to target: Int) -> Bool {
        let record = 2 + markIndex * 4
        let markClass = marks.u16(record)
        let markAnchor = marks.table16(record + 2)
        let targetAnchor = targets.table16(2 + (row * classCount + markClass) * 2)
        // 目标没有这一类的锚点时不算处理过，让后面的子表再试
        guard markIndex < marks.u16(0), markClass < classCount, row < targets.u16(0), !targetAnchor.isEmpty else { return false }
        buffer.markUnsafeToBreak(target, buffer.index + 1)
        let markPoint = anchor(markAnchor), basePoint = anchor(targetAnchor)
        let position = buffer.positions + buffer.index
        position.pointee.xOffset = saturated((basePoint.x - markPoint.x).rounded())
        position.pointee.yOffset = saturated((basePoint.y - markPoint.y).rounded())
        position.pointee.attachType = AttachType.mark
        position.pointee.attachChain = Int16(clamping: target - buffer.index)
        buffer.index += 1
        return true
    }

    /// 往回找最近的非记号字形；连续几个记号共用查找进度
    private func findBase(accept: (Int) -> Bool) -> Int? {
        if lastBaseUntil > buffer.index {
            lastBaseUntil = 0
            lastBase = -1
        }
        var iterator = inputIterator(from: buffer.index)
        iterator.properties = LookupFlag.ignoreMarks
        var j = buffer.index
        while j > lastBaseUntil {
            if test(buffer.info[j - 1], iterator, nil, 0) == .match, accept(j - 1) {
                lastBase = j - 1
                break
            }
            j -= 1
        }
        lastBaseUntil = buffer.index
        return lastBase == -1 ? nil : lastBase
    }

    /// 一个字拆成几个字形时，记号只贴第一个；中间夹着记号的除外
    private func isFirstOfSequence(_ i: Int) -> Bool {
        let glyph = buffer.info[i]
        if !glyph.isMultiplied || glyph.ligatureComponent == 0 || i == 0 { return true }
        let previous = buffer.info[i - 1]
        return previous.isMarkGlyph || !previous.isMultiplied || glyph.ligatureID != previous.ligatureID
            || glyph.ligatureComponent != previous.ligatureComponent + 1
    }

    private func positionMarkToBase(_ data: FontData) -> Bool {
        let mark = coverageIndex(data.table16(2), buffer.info[buffer.index].codepoint)
        guard mark >= 0, data.u16(0) == 1 else { return false }
        let baseCoverage = data.table16(4)
        guard let base = findBase(accept: { isFirstOfSequence($0) || coverageIndex(baseCoverage, buffer.info[$0].codepoint) >= 0 }) else { return false }
        let row = coverageIndex(baseCoverage, buffer.info[base].codepoint)
        guard row >= 0 else { return false }
        return attachMark(data.table16(8), mark, data.table16(10), row: row, classCount: data.u16(6), to: base)
    }

    private func positionMarkToLigature(_ data: FontData) -> Bool {
        let mark = coverageIndex(data.table16(2), buffer.info[buffer.index].codepoint)
        guard mark >= 0, data.u16(0) == 1, let ligature = findBase(accept: { _ in true }) else { return false }
        let row = coverageIndex(data.table16(4), buffer.info[ligature].codepoint)
        guard row >= 0 else { return false }
        let ligatures = data.table16(10)
        let components = row < ligatures.u16(0) ? ligatures.table16(2 + row * 2) : .empty
        let count = components.u16(0)
        guard count > 0 else { return false }
        let own = buffer.current
        let isOwnLigature = buffer.info[ligature].ligatureID != 0 && buffer.info[ligature].ligatureID == own.ligatureID && own.ligatureComponent > 0
        let component = isOwnLigature ? min(count, Int(own.ligatureComponent)) - 1 : count - 1
        return attachMark(data.table16(8), mark, components, row: component, classCount: data.u16(6), to: ligature)
    }

    private func positionMarkToMark(_ data: FontData) -> Bool {
        let mark = coverageIndex(data.table16(2), buffer.info[buffer.index].codepoint)
        guard mark >= 0, data.u16(0) == 1 else { return false }
        var iterator = inputIterator(from: buffer.index)
        iterator.properties = lookupProperties & ~LookupFlag.ignoreFlags
        guard retreat(&iterator, nil, 0), buffer.info[iterator.index].isMarkGlyph else { return false }
        let own = buffer.current, other = buffer.info[iterator.index]
        if own.ligatureID == other.ligatureID {
            guard own.ligatureID == 0 || own.ligatureComponent == other.ligatureComponent else { return false }
        } else {
            guard own.ligatureID > 0 && own.ligatureComponent == 0 || other.ligatureID > 0 && other.ligatureComponent == 0 else { return false }
        }
        let row = coverageIndex(data.table16(4), other.codepoint)
        guard row >= 0 else { return false }
        return attachMark(data.table16(8), mark, data.table16(10), row: row, classCount: data.u16(6), to: iterator.index)
    }
}

enum Attachment {
    /// 所有查找表跑完后，把附着链上父字形的偏移累加到子字形
    static func finishOffsets(_ buffer: ShapingBuffer) {
        if buffer.isRightToLeft {
            for i in stride(from: buffer.count - 1, through: 0, by: -1) where buffer.positions[i].attachChain != 0 { propagate(buffer, i, depth: 64) }
        } else {
            for i in 0..<buffer.count where buffer.positions[i].attachChain != 0 { propagate(buffer, i, depth: 64) }
        }
    }

    private static func propagate(_ buffer: ShapingBuffer, _ i: Int, depth: Int) {
        let positions = buffer.positions
        let j = i + Int(positions[i].attachChain), type = positions[i].attachType
        positions[i].attachChain = 0
        guard j >= 0, j < buffer.count, depth > 0 else { return }
        if positions[j].attachChain != 0 { propagate(buffer, j, depth: depth - 1) }
        positions[i].yOffset &+= positions[j].yOffset
        guard type & AttachType.cursive == 0 else { return }
        positions[i].xOffset &+= positions[j].xOffset
        let isForward = !buffer.isRightToLeft
        let low = min(i, j), high = max(i, j)
        let range = isForward ? low..<high : (low + 1)..<(high + 1)
        var distance: Int32 = 0
        for k in range { distance &+= positions[k].xAdvance }
        // 记号在基字后面（常见）时要退回去，在前面时要赶上来；从右往左则反过来
        positions[i].xOffset &+= (j < i) == isForward ? 0 &- distance : distance
    }
}
