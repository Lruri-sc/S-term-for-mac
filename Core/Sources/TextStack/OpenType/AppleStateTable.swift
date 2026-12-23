/// AAT 通用的"字形 → 值"查找表
struct AppleLookup {
    private let data: FontData
    private let format: Int
    private let unitSize: Int
    private let unitCount: Int
    private let glyphCount: Int

    init(_ data: FontData, glyphCount: Int) {
        self.data = data
        self.glyphCount = glyphCount
        format = data.u16(0)
        unitSize = data.u16(2)
        var count = data.u16(4)
        // 二分表末尾常有一条全 0xFFFF 的哨兵，不算数据
        if count > 0, [2, 4, 6].contains(format) {
            let last = 12 + (count - 1) * unitSize
            if data.u16(last) == 0xFFFF, format == 6 || data.u16(last + 2) == 0xFFFF { count -= 1 }
        }
        unitCount = count
    }

    func value(_ glyph: UInt32) -> Int? {
        let glyph = Int(glyph)
        // 0xFFFF 表示字形已经删掉；查找表的结尾标记也是它，别对上了
        guard glyph != 0xFFFF else { return nil }
        switch format {
        case 0:
            return glyph < glyphCount ? data.u16(2 + glyph * 2) : nil
        case 2, 4:
            guard let unit = search({ glyph > data.u16($0) ? 1 : glyph < data.u16($0 + 2) ? -1 : 0 }) else { return nil }
            return format == 2 ? data.u16(unit + 4) : data.u16(data.u16(unit + 4) + (glyph - data.u16(unit + 2)) * 2)
        case 6:
            guard let unit = search({ glyph - data.u16($0) }) else { return nil }
            return data.u16(unit + 2)
        case 8:
            let index = glyph - data.u16(2)
            return index >= 0 && index < data.u16(4) ? data.u16(6 + index * 2) : nil
        case 10:
            let index = glyph - data.u16(4), size = data.u16(2)
            guard index >= 0, index < data.u16(6) else { return nil }
            // 比 4 字节长的只留低 32 位
            return (max(0, size - 4)..<size).reduce(0) { $0 << 8 | data.u8(8 + index * size + $1) }
        default:
            return nil
        }
    }

    private func search(_ compare: (Int) -> Int) -> Int? {
        var low = 0, high = unitCount - 1
        while low <= high {
            let middle = (low + high) >> 1, unit = 12 + middle * unitSize
            let order = compare(unit)
            if order < 0 { high = middle - 1 } else if order > 0 { low = middle + 1 } else { return unit }
        }
        return nil
    }
}

/// AAT 状态机的表：扩展版（morx / kerx）和旧版（kern）字段宽度不同，这里抹平
final class AppleStateTable {
    enum GlyphClass {
        static let endOfText = 0
        static let outOfBounds = 1
        static let deletedGlyph = 2
    }
    static let dontAdvance = 0x4000

    let data: FontData
    private let isExtended: Bool
    private let classCount: Int
    private let classLookup: AppleLookup
    private let classTable: FontData
    private let states: Int
    private let entries: Int
    private let entrySize: Int
    /// 每个字形的类别，查过一次就记住
    private let classCache: UnsafeMutablePointer<UInt16>
    private let glyphCount: Int

    init(_ data: FontData, isExtended: Bool, entryDataSize: Int, glyphCount: Int) {
        self.data = data
        self.isExtended = isExtended
        self.glyphCount = glyphCount
        classCount = isExtended ? data.u32(0) : data.u16(0)
        classTable = isExtended ? data.table32(4) : data.table16(2)
        states = isExtended ? data.u32(8) : data.u16(4)
        entries = isExtended ? data.u32(12) : data.u16(6)
        entrySize = 4 + entryDataSize
        classLookup = AppleLookup(isExtended ? classTable : .empty, glyphCount: glyphCount)
        classCache = .allocate(capacity: max(glyphCount, 1))
        classCache.initialize(repeating: .max, count: max(glyphCount, 1))
    }

    deinit { classCache.deallocate() }

    @inline(__always) func glyphClass(_ glyph: UInt32) -> Int {
        if glyph == ShapingBuffer.deletedGlyph { return GlyphClass.deletedGlyph }
        // 字体会拿不存在的字形号（比如 Zapfino 的 32000）当记号，在几张子表之间传话，所以超出字形总数也得查
        guard Int(glyph) < glyphCount else { return lookUpClass(glyph) }
        let known = classCache[Int(glyph)]
        if known != .max { return Int(known) }
        let value = lookUpClass(glyph)
        classCache[Int(glyph)] = UInt16(truncatingIfNeeded: value)
        return value
    }

    private func lookUpClass(_ glyph: UInt32) -> Int {
        var value = GlyphClass.outOfBounds
        if isExtended {
            value = classLookup.value(glyph) ?? GlyphClass.outOfBounds
        } else {
            let index = Int(glyph) - classTable.u16(0)
            if index >= 0, index < classTable.u16(2) { value = classTable.u8(4 + index) }
        }
        return value < classCount ? value : GlyphClass.outOfBounds
    }

    struct Entry {
        let offset: Int
        let newState: Int
        let flags: Int
        @inline(__always) var staysPut: Bool { flags & AppleStateTable.dontAdvance != 0 }
    }

    @inline(__always) func entry(state: Int, glyphClass: Int) -> Entry {
        let cell = state * classCount + glyphClass
        let index = isExtended ? data.u16(states + cell * 2) : data.u8(states + cell)
        let offset = entries + index * entrySize
        let target = data.u16(offset)
        let newState = isExtended ? target : classCount > 0 ? (target - states) / classCount : 0
        return Entry(offset: offset, newState: newState, flags: data.u16(offset + 2))
    }

    /// 条目后面附带的第 index 个 u16
    @inline(__always) func value(_ entry: Entry, _ index: Int) -> Int { data.u16(entry.offset + 4 + index * 2) }

    /// 逐字形驱动状态机，顺便标出哪些位置不能断行
    @inline(__always)
    func drive(_ buffer: ShapingBuffer, isActionable: (Entry) -> Bool, transition: (Entry) -> Void) {
        var state = 0
        var operationsLeft = max(buffer.count * 64, 16384)
        if !buffer.hasOutput { buffer.index = 0 }
        while true {
            let isInside = buffer.index < buffer.count
            let currentClass = isInside ? glyphClass(buffer.info[buffer.index].codepoint) : GlyphClass.endOfText
            let entry = entry(state: state, glyphClass: currentClass)

            if isInside, buffer.backtrackCount > 0, !isSafeToBreak(before: entry, state, currentClass, isActionable) {
                buffer.markUnsafeToBreakFromOutput(buffer.backtrackCount - 1, buffer.index + 1)
            }
            transition(entry)
            state = entry.newState
            if buffer.index >= buffer.count { break }
            operationsLeft -= 1
            if !entry.staysPut || operationsLeft <= 0 { buffer.nextGlyph() }
        }
    }

    /// 在这个字形前断开，前后各自重新整形的结果会不会一样
    @inline(__always)
    private func isSafeToBreak(before entry: Entry, _ state: Int, _ currentClass: Int, _ isActionable: (Entry) -> Bool) -> Bool {
        if isActionable(entry) { return false }
        if state != 0, !(entry.staysPut && entry.newState == 0) {
            let fresh = self.entry(state: 0, glyphClass: currentClass)
            guard !isActionable(fresh), fresh.newState == entry.newState, fresh.staysPut == entry.staysPut else { return false }
        }
        return !isActionable(self.entry(state: state, glyphClass: GlyphClass.endOfText))
    }
}

extension ShapingBuffer {
    /// AAT 里"这个字形被删掉了"的占位字形号
    static let deletedGlyph: UInt32 = 0xFFFF
}
