import Basics
import CoreGraphics

/// 整形器一次产出的一串字形，按画出来的先后（从左到右）排。切成小段时共用这一份，不复制。
final class GlyphStorage {
    let ids: [CGGlyph]
    /// 前进宽度，16.16 定点的设备像素。逐个累加的误差会影响折行点，所以不能换成浮点
    let advances: [Int32]
    /// 每个字形对应哪个字符（整段文字里的 UTF-16 下标）。从左到右的文字里递增，从右到左的递减
    let characters: [Int32]
    /// 在这个字形前面断开、两边各自重新整形，结果和不断开一样
    let safeToBreak: [Bool]
    /// 画的时候相对笔位置的偏移（y 向下为正）；空数组 = 全都不偏
    let offsets: [CGVector]

    init(ids: [CGGlyph], advances: [Int32], characters: [Int32], safeToBreak: [Bool], offsets: [CGVector] = []) {
        self.ids = ids
        self.advances = advances
        self.characters = characters
        self.safeToBreak = safeToBreak
        self.offsets = offsets
    }
}

/// 字体样式相同、方向相同的一段文字整形后的结果，对应 Blink 的 ShapeResult / ShapeResultView。
/// 所有字符下标都是整段文字里的 UTF-16 下标。
final class ShapedText {
    /// 同一个字体面画的一截
    struct Run {
        let face: FontFace
        let storage: GlyphStorage
        /// storage 里的下标
        let glyphs: Range<Int>
        let start: Int
        let end: Int
        /// Blink 每截各自存一个单精度宽度再相加，照做才能在 1/64 像素的边界上取整一致
        let width: Float

        init(face: FontFace, storage: GlyphStorage, glyphs: Range<Int>, start: Int, end: Int) {
            self.face = face; self.storage = storage; self.glyphs = glyphs; self.start = start; self.end = end
            var total: Int64 = 0
            for i in glyphs { total += Int64(storage.advances[i]) }
            width = Float(max(total, 0)) / 65536
        }
    }

    let start: Int
    let end: Int
    let isRTL: Bool
    /// 从左到右的顺序（不是文字的逻辑顺序）
    let runs: [Run]
    private(set) var width: Float
    private var table: PositionTable?

    init(start: Int, end: Int, isRTL: Bool, runs: [Run]) {
        self.start = start; self.end = end; self.isRTL = isRTL; self.runs = runs
        width = runs.count == 1 ? runs[0].width : runs.reduce(0) { $0 + $1.width }
    }

    var count: Int { end - start }
    /// 宽度向上取整到 1/64 像素，不为负
    var snappedWidth: LayoutUnit { max(LayoutUnit.ceil(Double(width)), .zero) }

    // MARK: - 切片和拼接

    /// [from, to) 这一小段，字形原样照搬，不重新整形
    func slice(_ from: Int, _ to: Int) -> ShapedText {
        let from = max(from, start), to = min(to, end)
        if from == start && to == end { return self }
        return ShapedText(start: from, end: to, isRTL: isRTL, runs: runs.compactMap { ShapedText.subrun($0, from, to, isRTL) })
    }

    /// 把逻辑顺序相邻的几段接成一段
    static func joined(_ parts: [ShapedText]) -> ShapedText {
        guard parts.count > 1, let first = parts.first, let last = parts.last else { return parts[0] }
        return ShapedText(start: first.start, end: last.end, isRTL: first.isRTL,
                          runs: first.isRTL ? parts.reversed().flatMap(\.runs) : parts.flatMap(\.runs))
    }

    private static func subrun(_ run: Run, _ from: Int, _ to: Int, _ isRTL: Bool) -> Run? {
        guard from < run.end, to > run.start else { return nil }
        if from <= run.start && to >= run.end { return run }
        let lower = max(from, run.start), upper = min(to, run.end)
        let characters = run.storage.characters
        // 一个字形对应好几个字符时，归第一个字符所在的那一段
        let glyphs: Range<Int>
        if isRTL {
            let first = firstIndex(in: run.glyphs) { Int(characters[$0]) < upper }
            glyphs = first..<firstIndex(in: first..<run.glyphs.upperBound) { Int(characters[$0]) < lower }
        } else {
            let first = firstIndex(in: run.glyphs) { Int(characters[$0]) >= lower }
            glyphs = first..<firstIndex(in: first..<run.glyphs.upperBound) { Int(characters[$0]) >= upper }
        }
        return Run(face: run.face, storage: run.storage, glyphs: glyphs, start: lower, end: upper)
    }

    /// 高亮的边界可能落在连字中间：一起画的得是整个字形，再由裁剪切开
    func expandedToGlyphs(_ range: Range<Int>) -> Range<Int> {
        var from = range.lowerBound, to = range.upperBound
        for run in runs {
            var clusterEnd = run.end
            for step in 0..<run.glyphs.count {
                let i = isRTL ? run.glyphs.lowerBound + step : run.glyphs.upperBound - 1 - step
                let clusterStart = Int(run.storage.characters[i])
                if clusterStart < to && clusterEnd > from { (from, to) = (min(from, clusterStart), max(to, clusterEnd)) }
                clusterEnd = clusterStart
            }
        }
        return from..<to
    }

    /// 二分找第一个满足条件的下标；都不满足就是 upperBound
    private static func firstIndex(in range: Range<Int>, where matches: (Int) -> Bool) -> Int {
        var low = range.lowerBound, high = range.upperBound
        while low < high {
            let middle = (low + high) / 2
            if matches(middle) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    // MARK: - 折行时查的表

    private struct PositionTable {
        /// 从左数第 i 个字符的左边缘
        var positions: [LayoutUnit]
        var isClusterBase: [Bool]
        var isSafe: [Bool]
    }

    private func positionTable() -> PositionTable {
        if let table { return table }
        let count = self.count
        var made = PositionTable(positions: [], isClusterBase: [], isSafe: [])
        made.positions.reserveCapacity(count)
        made.isClusterBase.reserveCapacity(count)
        made.isSafe.reserveCapacity(count)
        func add(_ position: LayoutUnit, _ isBase: Bool, _ isSafe: Bool) {
            made.positions.append(position); made.isClusterBase.append(isBase); made.isSafe.append(isSafe)
        }
        func ceil(_ fixed: Int64) -> LayoutUnit { LayoutUnit(raw: Int32(truncatingIfNeeded: (fixed + 1023) >> 10)) }

        var total: Int64 = 0
        var last = LayoutUnit.zero
        var next = 0
        var isMonospaced = !isRTL
        var glyphCount = 0
        let commonAdvance = runs.first(where: { !$0.glyphs.isEmpty }).map { $0.storage.advances[$0.glyphs.lowerBound] }
        for run in runs {
            let storage = run.storage
            for i in run.glyphs {
                let logical = Int(storage.characters[i]) - start
                let visual = isRTL ? count - logical - 1 : logical
                if next <= visual {
                    // 自己没有字形的字符（连字的后半、代理对的后一半）跟着前一个字符走
                    let filler = isRTL ? ceil(total) : last
                    for _ in next..<visual { add(filler, false, false) }
                    last = ceil(total)
                    add(last, true, storage.safeToBreak[i])
                }
                if isMonospaced, storage.advances[i] != commonAdvance || visual != glyphCount { isMonospaced = false }
                glyphCount += 1
                total += Int64(storage.advances[i])
                next = visual + 1
            }
        }
        if next < count {
            let filler = isRTL ? ceil(total) : last
            for _ in next..<count { add(filler, false, false) }
        }
        // 每个字符恰好一个字形、宽度全一样时，Blink 只存一个宽度，顺带把每处都当成可以安全断开
        if isMonospaced && count > 1 && glyphCount == count { made.isSafe = [Bool](repeating: true, count: count) }
        width = Float(total) / 65536
        table = made
        return made
    }

    /// offset 之前所有字符的宽度
    func position(of offset: Int) -> LayoutUnit {
        let table = positionTable()
        let index = offset - start
        if !isRTL { return index < count ? table.positions[index] : LayoutUnit.ceil(Double(width)) }
        if index >= count { return .zero }
        for visual in (count - index - 1)..<count where table.isClusterBase[visual] {
            return visual + 1 < count ? table.positions[visual + 1] : LayoutUnit.ceil(Double(width))
        }
        return LayoutUnit.ceil(Double(width))
    }

    /// 从左边起 x 宽的地方最多能放到哪个字符之前
    func offset(at x: LayoutUnit) -> Int {
        let table = positionTable()
        if x <= .zero { return isRTL ? end : start }
        if Float(x.double) >= width { return isRTL ? start : end }
        var low = 0, high = count - 1
        while low <= high {
            let middle = (low + high) / 2
            let position = table.positions[middle]
            if position <= x && (middle + 1 == count || table.positions[middle + 1] > x) {
                if !isRTL { return start + middle }
                return start + (position == x ? count - middle : count - middle - 1)
            }
            if x < position { high = middle - 1 } else { low = middle + 1 }
        }
        return start
    }

    /// 从段首开始画时第一个字形要不要重新整形
    var isStartSafe: Bool {
        guard let run = isRTL ? runs.last : runs.first, !run.glyphs.isEmpty else { return false }
        let glyph = isRTL ? run.glyphs.upperBound - 1 : run.glyphs.lowerBound
        return run.storage.safeToBreak[glyph] && Int(run.storage.characters[glyph]) == start
    }

    /// 安全的断口离得再远就不找了，在最近的字之间断开。正常文字隔几个字就有；成堆的记号能把一整行连成一片，
    /// 每折一行都把剩下的全部重新整形的话，一行就要几十秒
    private static let farthestSafe = 512

    /// offset 处或之后第一个可以安全断开的位置；没有就是段尾
    func nextSafe(from offset: Int) -> Int {
        let safe = firstCluster(from: offset, onlySafe: true)
        return safe - offset > ShapedText.farthestSafe ? firstCluster(from: offset, onlySafe: false) : safe
    }

    /// offset 处或之前最后一个可以安全断开的位置；没有就是段首
    func previousSafe(from offset: Int) -> Int {
        if offset >= end { return end }
        let safe = lastCluster(through: offset, onlySafe: true)
        return offset - safe > ShapedText.farthestSafe ? lastCluster(through: offset, onlySafe: false) : safe
    }

    private func firstCluster(from offset: Int, onlySafe: Bool) -> Int {
        if isRTL { return clusterStarts(onlySafe: onlySafe).first { $0 >= offset } ?? end }
        let table = positionTable(), matches = onlySafe ? table.isSafe : table.isClusterBase
        return (offset..<end).first { matches[$0 - start] } ?? end
    }

    private func lastCluster(through offset: Int, onlySafe: Bool) -> Int {
        if isRTL { return clusterStarts(onlySafe: onlySafe).last { $0 <= offset } ?? start }
        let table = positionTable(), matches = onlySafe ? table.isSafe : table.isClusterBase
        return (start...offset).last { matches[$0 - start] } ?? start
    }

    /// 从小到大
    private func clusterStarts(onlySafe: Bool) -> [Int] {
        var result: [Int] = []
        for run in runs { for i in run.glyphs where !onlySafe || run.storage.safeToBreak[i] { result.append(Int(run.storage.characters[i])) } }
        return result.sorted()
    }
}
