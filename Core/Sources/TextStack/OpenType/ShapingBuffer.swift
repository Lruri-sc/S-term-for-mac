/// 整形过程中的一个字形；查字形之前 `codepoint` 是码位，之后是字形号。
struct GlyphInfo {
    var codepoint: UInt32 = 0
    /// 低 3 位是"从这里断行要重新整形"之类的标志，其余是各特性的开关
    var mask: UInt32 = 0
    var cluster: Int32 = 0
    /// 规范化阶段先查好的字形号
    var glyph: UInt32 = 0
    var unicodeProperties: UInt16 = 0
    var glyphProperties: UInt16 = 0
    var ligatureProperties: UInt8 = 0
    /// 各文种整形器自己的标记（阿拉伯字母连写形态、谚文字母位置）
    var shaperMark: UInt8 = 0
}

struct GlyphPosition {
    var xAdvance: Int32 = 0
    var xOffset: Int32 = 0
    var yOffset: Int32 = 0
    /// 附着到哪个字形（相对下标）；0 = 没有附着
    var attachChain: Int16 = 0
    var attachType: UInt8 = 0
}

enum GlyphFlag {
    /// 在这个字形的簇前面断行，两边的字形会变，必须重新整形
    static let unsafeToBreak: UInt32 = 1
    static let all: UInt32 = 7
}

/// `GlyphInfo.unicodeProperties` 的位布局：低 5 位是通用类别，高 8 位随类别复用
enum UnicodeBits {
    static let category: UInt16 = 0x1F
    static let ignorable: UInt16 = 0x20
    static let hidden: UInt16 = 0x40
    static let continuation: UInt16 = 0x80
    static let zwj: UInt16 = 0x100
    static let zwnj: UInt16 = 0x200
    static let variationSelector: UInt16 = 0x400
    static let aatDeleted: UInt16 = 0x800
}

enum GlyphBits {
    static let base: UInt16 = 2
    static let ligature: UInt16 = 4
    static let mark: UInt16 = 8
    static let classMask: UInt16 = 0x0E
    static let substituted: UInt16 = 0x10
    static let ligated: UInt16 = 0x20
    static let multiplied: UInt16 = 0x40
    static let preserved: UInt16 = 0x70
}

extension GlyphInfo {
    @inline(__always) var category: UInt8 {
        get { UInt8(unicodeProperties & UnicodeBits.category) }
        // 高 8 位随类别复用，换了类别就没意义了
        set { unicodeProperties = unicodeProperties & (0xFF & ~UnicodeBits.category) | UInt16(newValue) }
    }
    @inline(__always) var isUnicodeMark: Bool { GeneralCategory.isMark(category) }
    @inline(__always) var isFormat: Bool { category == GeneralCategory.format }
    @inline(__always) var isZWJ: Bool { isFormat && unicodeProperties & UnicodeBits.zwj != 0 }
    @inline(__always) var isZWNJ: Bool { isFormat && unicodeProperties & UnicodeBits.zwnj != 0 }
    @inline(__always) var isVariationSelector: Bool { isFormat && unicodeProperties & UnicodeBits.variationSelector != 0 }
    @inline(__always) var isAATDeleted: Bool { isFormat && unicodeProperties & UnicodeBits.aatDeleted != 0 }
    @inline(__always) var isHidden: Bool { unicodeProperties & UnicodeBits.hidden != 0 }
    @inline(__always) var isContinuation: Bool { unicodeProperties & UnicodeBits.continuation != 0 }
    @inline(__always) var isDefaultIgnorable: Bool { unicodeProperties & UnicodeBits.ignorable != 0 && !isSubstituted }

    /// 修正过的组合类；只有组合记号才有
    @inline(__always) var combiningClass: UInt8 {
        get { isUnicodeMark ? UInt8(unicodeProperties >> 8) : 0 }
        set { if isUnicodeMark { unicodeProperties = unicodeProperties & 0xFF | UInt16(newValue) << 8 } }
    }

    @inline(__always) var isSubstituted: Bool { glyphProperties & GlyphBits.substituted != 0 }
    @inline(__always) var isBaseGlyph: Bool { glyphProperties & GlyphBits.base != 0 }
    @inline(__always) var isLigatureGlyph: Bool { glyphProperties & GlyphBits.ligature != 0 }
    @inline(__always) var isMarkGlyph: Bool { glyphProperties & GlyphBits.mark != 0 }
    @inline(__always) var isLigated: Bool { glyphProperties & GlyphBits.ligated != 0 }
    @inline(__always) var isMultiplied: Bool { glyphProperties & GlyphBits.multiplied != 0 }

    // 连字归属：高 3 位是连字编号，0x10 位表示"自己就是连字"，低 4 位是部件数或部件号
    private static let isLigatureBase: UInt8 = 0x10
    @inline(__always) var ligatureID: UInt8 { ligatureProperties >> 5 }
    @inline(__always) var isLigatureItself: Bool { ligatureProperties & GlyphInfo.isLigatureBase != 0 }
    @inline(__always) var ligatureComponent: UInt8 { isLigatureItself ? 0 : ligatureProperties & 0x0F }
    @inline(__always) var ligatureComponentCount: Int {
        glyphProperties & GlyphBits.ligature != 0 && isLigatureItself ? Int(ligatureProperties & 0x0F) : 1
    }
    @inline(__always) mutating func setLigature(id: UInt8, components: Int) {
        ligatureProperties = id << 5 | GlyphInfo.isLigatureBase | UInt8(components & 0x0F)
    }
    @inline(__always) mutating func setLigatureMark(id: UInt8, component: Int) {
        ligatureProperties = id << 5 | UInt8(component & 0x0F)
    }
}

/// 整形缓冲区：输入一列、输出一列，外加位置。对应 hb_buffer_t（簇级别固定为 monotone graphemes，Blink 用的默认值）。
/// 这几个成员每处理一个字形要读写好多次，运行时的独占访问检查占到整形时间的四分之一，所以关掉；整形全在主线程，也没有重叠访问。
final class ShapingBuffer {
    @exclusivity(unchecked) private(set) var info: UnsafeMutablePointer<GlyphInfo>
    @exclusivity(unchecked) private(set) var out: UnsafeMutablePointer<GlyphInfo>
    @exclusivity(unchecked) private(set) var positions: UnsafeMutablePointer<GlyphPosition>
    @exclusivity(unchecked) private var capacity: Int

    @exclusivity(unchecked) var count = 0
    @exclusivity(unchecked) var outCount = 0
    @exclusivity(unchecked) var index = 0
    @exclusivity(unchecked) private(set) var hasOutput = false

    var isRightToLeft = false
    /// 这段文字前后的上下文（码位，各自从近到远），阿拉伯字母要看它决定连写形态
    var precedingContext: [UInt32] = []
    var followingContext: [UInt32] = []

    private var serial: UInt8 = 0
    /// 最多变成多少个字形
    private var maximumCount = Int.max

    init() {
        capacity = 256
        info = .allocate(capacity: capacity)
        out = .allocate(capacity: capacity)
        positions = .allocate(capacity: capacity)
        info.initialize(repeating: GlyphInfo(), count: capacity)
        out.initialize(repeating: GlyphInfo(), count: capacity)
        positions.initialize(repeating: GlyphPosition(), count: capacity)
    }

    deinit {
        info.deallocate()
        out.deallocate()
        positions.deallocate()
    }

    func reset() {
        count = 0
        outCount = 0
        index = 0
        hasOutput = false
        serial = 0
        precedingContext.removeAll(keepingCapacity: true)
        followingContext.removeAll(keepingCapacity: true)
    }

    private func reserve(_ wanted: Int) {
        guard wanted > capacity else { return }
        let newCapacity = max(wanted, capacity * 2)
        func grow<T>(_ pointer: inout UnsafeMutablePointer<T>, _ filler: T) {
            let bigger = UnsafeMutablePointer<T>.allocate(capacity: newCapacity)
            bigger.initialize(from: pointer, count: capacity)
            (bigger + capacity).initialize(repeating: filler, count: newCapacity - capacity)
            pointer.deallocate()
            pointer = bigger
        }
        grow(&info, GlyphInfo())
        grow(&out, GlyphInfo())
        grow(&positions, GlyphPosition())
        capacity = newCapacity
    }

    @inline(__always) func append(_ codepoint: UInt32, cluster: Int32) {
        if count == capacity { reserve(count + 1) }
        info[count] = GlyphInfo(codepoint: codepoint, cluster: cluster)
        count += 1
    }

    /// 坏字体能让几个字没完没了地变多，和 HarfBuzz 一样设个上限
    func limitGrowth() { maximumCount = max(count * 64, 16384) }

    /// 再多输出 `extra` 个会不会超过上限
    func hasRoom(for extra: Int) -> Bool { outCount + lookaheadCount + extra <= maximumCount }

    func replaceAll(_ glyphs: [(GlyphInfo, GlyphPosition)]) {
        reserve(glyphs.count)
        for (i, glyph) in glyphs.enumerated() { (info[i], positions[i]) = glyph }
        count = glyphs.count
    }

    func clearPositions() {
        reserve(count)
        positions.update(repeating: GlyphPosition(), count: count)
    }

    // MARK: 输入 → 输出

    @inline(__always) var current: GlyphInfo {
        get { info[index] }
        _modify { yield &info[index] }
    }
    @inline(__always) var backtrackCount: Int { hasOutput ? outCount : index }
    @inline(__always) var lookaheadCount: Int { count - index }
    /// 回看用的那一列：有输出时看输出
    @inline(__always) var backtrackInfo: UnsafeMutablePointer<GlyphInfo> { hasOutput ? out : info }

    func nextSerial() -> UInt8 {
        serial &+= 1
        if serial == 0 { serial = 1 }
        return serial
    }

    func clearOutput() {
        hasOutput = true
        index = 0
        outCount = 0
    }

    /// 把没处理完的抄过去，输出变成新的输入
    func sync() {
        if hasOutput {
            nextGlyphs(count - index)
            swap(&info, &out)
            count = outCount
        }
        hasOutput = false
        outCount = 0
        index = 0
    }

    @inline(__always) func nextGlyph() {
        if hasOutput {
            if outCount == capacity { reserve(outCount + 1) }
            out[outCount] = info[index]
            outCount += 1
        }
        index += 1
    }

    func nextGlyphs(_ amount: Int) {
        guard amount > 0 else { return }
        if hasOutput {
            reserve(outCount + amount)
            (out + outCount).update(from: info + index, count: amount)
            outCount += amount
        }
        index += amount
    }

    @inline(__always) func skipGlyph() { index += 1 }

    /// 用 replacements 换掉输入里接下来的 consumed 个字形
    func replaceGlyphs(_ consumed: Int, with replacements: [UInt32]) {
        if consumed > 1 { mergeClusters(index, index + consumed) }
        reserve(outCount + replacements.count)
        let original = index < count ? info[index] : out[outCount - 1]
        for glyph in replacements {
            out[outCount] = original
            out[outCount].codepoint = glyph
            outCount += 1
        }
        index += consumed
    }

    @inline(__always) func replaceGlyph(_ glyph: UInt32) {
        reserve(outCount + 1)
        out[outCount] = info[index]
        out[outCount].codepoint = glyph
        outCount += 1
        index += 1
    }

    /// 多输出一个字形，不消耗输入
    @inline(__always) func outputGlyph(_ glyph: UInt32) {
        reserve(outCount + 1)
        out[outCount] = index < count ? info[index] : out[outCount - 1]
        out[outCount].codepoint = glyph
        outCount += 1
    }

    @inline(__always) func copyGlyph() { outputGlyph(info[index].codepoint) }

    /// 把输出游标移到第 target 个：往前就继续抄，往回就把输出退还给输入
    func move(to target: Int) {
        guard hasOutput else {
            index = target
            return
        }
        if outCount < target {
            nextGlyphs(target - outCount)
        } else if outCount > target {
            let returned = outCount - target
            if index < returned { shiftForward(returned - index) }
            index -= returned
            outCount -= returned
            (info + index).update(from: out + outCount, count: returned)
        }
    }

    private func shiftForward(_ amount: Int) {
        reserve(count + amount)
        // 从后往前搬，避免覆盖还没搬的
        var i = count - 1
        while i >= index {
            info[i + amount] = info[i]
            i -= 1
        }
        count += amount
        index += amount
    }

    // MARK: 簇

    @inline(__always) private func setCluster(_ glyph: inout GlyphInfo, _ cluster: Int32, flags: UInt32 = 0) {
        if glyph.cluster != cluster { glyph.mask = glyph.mask & ~GlyphFlag.all | flags & GlyphFlag.all }
        glyph.cluster = cluster
    }

    func mergeClusters(_ start: Int, _ end: Int) {
        guard end - start >= 2 else { return }
        var start = start, end = end
        var cluster = info[start].cluster
        for i in (start + 1)..<end { cluster = min(cluster, info[i].cluster) }
        if cluster != info[end - 1].cluster {
            while end < count, info[end - 1].cluster == info[end].cluster { end += 1 }
        }
        if cluster != info[start].cluster {
            while index < start, info[start - 1].cluster == info[start].cluster { start -= 1 }
        }
        if index == start, info[start].cluster != cluster {
            var i = outCount
            while i > 0, out[i - 1].cluster == info[start].cluster {
                setCluster(&out[i - 1], cluster)
                i -= 1
            }
        }
        for i in start..<end { setCluster(&info[i], cluster) }
    }

    func mergeOutClusters(_ start: Int, _ end: Int) {
        guard end - start >= 2 else { return }
        var start = start, end = end
        var cluster = out[start].cluster
        for i in (start + 1)..<end { cluster = min(cluster, out[i].cluster) }
        while start > 0, out[start - 1].cluster == out[start].cluster { start -= 1 }
        while end < outCount, out[end - 1].cluster == out[end].cluster { end += 1 }
        if end == outCount {
            var i = index
            while i < count, info[i].cluster == out[end - 1].cluster {
                setCluster(&info[i], cluster)
                i += 1
            }
        }
        for i in start..<end { setCluster(&out[i], cluster) }
    }

    /// 丢掉当前字形；它是某个簇的最后一个字形时，把那个簇并到旁边
    func deleteGlyph() {
        let cluster = info[index].cluster
        let survives = index + 1 < count && cluster == info[index + 1].cluster || outCount > 0 && cluster == out[outCount - 1].cluster
        if !survives {
            if outCount > 0 {
                if cluster < out[outCount - 1].cluster {
                    let flags = info[index].mask
                    let old = out[outCount - 1].cluster
                    var i = outCount
                    while i > 0, out[i - 1].cluster == old {
                        setCluster(&out[i - 1], cluster, flags: flags)
                        i -= 1
                    }
                }
            } else if index + 1 < count {
                mergeClusters(index, index + 2)
            }
        }
        skipGlyph()
    }

    /// 定位阶段之后删字形：位置跟着一起挪
    func deleteGlyphsInPlace(where shouldDelete: (GlyphInfo) -> Bool) {
        var kept = 0
        for i in 0..<count {
            if shouldDelete(info[i]) {
                let cluster = info[i].cluster
                if i + 1 < count, cluster == info[i + 1].cluster { continue }
                if kept > 0 {
                    if cluster < info[kept - 1].cluster {
                        let flags = info[i].mask
                        let old = info[kept - 1].cluster
                        var k = kept
                        while k > 0, info[k - 1].cluster == old {
                            setCluster(&info[k - 1], cluster, flags: flags)
                            k -= 1
                        }
                    }
                    continue
                }
                if i + 1 < count { mergeClusters(i, i + 2) }
                continue
            }
            if kept != i {
                info[kept] = info[i]
                positions[kept] = positions[i]
            }
            kept += 1
        }
        count = kept
    }

    /// 稳定排序；换过位置的字并成一簇
    func sortByCombiningClass(_ start: Int, _ end: Int) {
        for i in (start + 1)..<max(end, start + 1) {
            let moved = info[i], combiningClass = moved.combiningClass
            var j = i
            while j > start, info[j - 1].combiningClass > combiningClass { j -= 1 }
            guard j < i else { continue }
            mergeClusters(j, i + 1)
            let merged = info[i]
            for k in stride(from: i, to: j, by: -1) { info[k] = info[k - 1] }
            info[j] = merged
        }
    }

    // MARK: 断行安全标志

    /// 标记 [start, end) 里的字形互相影响，不能从中间断开
    func markUnsafeToBreak(_ start: Int, _ end: Int) {
        guard end >= start, end - start <= 255 else { return }
        let end = min(end, count)
        guard end - start >= 2 else { return }
        flagUnsafe(info, start, end, minimumCluster: min(info[start].cluster, info[end - 1].cluster))
    }

    /// 同上，但 start 是输出列的下标、end 是输入列的下标
    func markUnsafeToBreakFromOutput(_ start: Int, _ end: Int) {
        guard hasOutput else {
            markUnsafeToBreak(start, end)
            return
        }
        guard end >= start, end - start <= 255 else { return }
        let end = min(end, count)
        var cluster = Int32.max
        if start < outCount { cluster = min(cluster, min(out[start].cluster, out[outCount - 1].cluster)) }
        if index < end { cluster = min(cluster, min(info[index].cluster, info[end - 1].cluster)) }
        flagUnsafe(out, start, outCount, minimumCluster: cluster)
        flagUnsafe(info, index, end, minimumCluster: cluster)
    }

    @inline(__always)
    private func flagUnsafe(_ column: UnsafeMutablePointer<GlyphInfo>, _ start: Int, _ end: Int, minimumCluster: Int32) {
        var i = start
        while i < end {
            if column[i].cluster != minimumCluster { column[i].mask |= GlyphFlag.unsafeToBreak }
            i += 1
        }
    }

    // MARK: 翻转

    func reverse() {
        reverseRange(0, count)
        guard count > 1 else { return }
        var i = 0, j = count - 1
        while i < j {
            swap(&positions[i], &positions[j])
            i += 1
            j -= 1
        }
    }

    private func reverseRange(_ start: Int, _ end: Int) {
        guard end - start >= 2 else { return }
        var i = start, j = end - 1
        while i < j {
            swap(&info[i], &info[j])
            i += 1
            j -= 1
        }
    }

    /// 按字素簇翻转：簇内部的先后不变
    func reverseGraphemes() {
        guard count > 0 else { return }
        var start = 0
        for i in 1..<count where !info[i].isContinuation {
            reverseRange(start, i)
            start = i
        }
        reverseRange(start, count)
        reverseRange(0, count)
    }

    func digest() -> GlyphDigest {
        var digest = GlyphDigest()
        for i in 0..<count { digest.insert(info[i].codepoint) }
        return digest
    }
}
