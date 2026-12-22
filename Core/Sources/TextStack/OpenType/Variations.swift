import Foundation

/// 可变字体的增量数据（ItemVariationStore）：给一组规范化坐标，算某个值要加多少。
struct VariationStore {
    private let data: FontData

    init(_ data: FontData) { self.data = data }

    static let none = VariationStore(.empty)

    func delta(outer: Int, inner: Int, coordinates: [Int]) -> Float {
        guard data.u16(0) == 1, outer < data.u16(6) else { return 0 }
        let regions = data.table32(2)
        let block = data.table32(8 + outer * 4)
        let rowCount = block.u16(0), wordField = block.u16(2), regionCount = block.u16(4)
        guard inner < rowCount else { return 0 }
        let hasLongWords = wordField & 0x8000 != 0
        let wordCount = wordField & 0x7FFF
        let wide = hasLongWords ? 4 : 2, narrow = hasLongWords ? 2 : 1
        let rowSize = wordCount * wide + (regionCount - wordCount) * narrow
        var cursor = 6 + regionCount * 2 + inner * rowSize
        var sum: Float = 0
        for i in 0..<regionCount {
            let value: Int
            if i < wordCount {
                value = hasLongWords ? block.i32(cursor) : block.i16(cursor)
                cursor += wide
            } else {
                value = hasLongWords ? block.i16(cursor) : Int(Int8(truncatingIfNeeded: block.u8(cursor)))
                cursor += narrow
            }
            guard value != 0 else { continue }
            sum += Float(value) * scalar(regions, block.u16(6 + i * 2), coordinates)
        }
        return sum
    }

    private func scalar(_ regions: FontData, _ region: Int, _ coordinates: [Int]) -> Float {
        let axisCount = regions.u16(0)
        guard region < regions.u16(2) else { return 0 }
        var result: Float = 1
        for axis in 0..<axisCount {
            let record = 4 + (region * axisCount + axis) * 6
            let factor = VariationStore.axisFactor(
                start: regions.i16(record), peak: regions.i16(record + 2), end: regions.i16(record + 4),
                coordinate: axis < coordinates.count ? coordinates[axis] : 0)
            if factor == 0 { return 0 }
            result *= factor
        }
        return result
    }

    private static func axisFactor(start: Int, peak: Int, end: Int, coordinate: Int) -> Float {
        if peak == 0 || coordinate == peak { return 1 }
        if coordinate == 0 { return 0 }
        if start > peak || peak > end || start < 0 && end > 0 { return 1 }
        if coordinate <= start || end <= coordinate { return 0 }
        return coordinate < peak ? Float(coordinate - start) / Float(peak - start) : Float(end - coordinate) / Float(end - peak)
    }
}

/// 字形 → (outer, inner) 的映射表（HVAR、avar2 用）
struct VariationIndexMap {
    let data: FontData

    func index(of glyph: Int) -> (outer: Int, inner: Int) {
        let isLong = data.u8(0) == 1
        let count = isLong ? data.u32(2) : data.u16(2)
        guard count > 0 else { return (glyph >> 16, glyph & 0xFFFF) }
        let format = data.u8(1)
        let width = (format >> 4 & 3) + 1, innerBits = (format & 0xF) + 1
        let start = (isLong ? 6 : 4) + min(glyph, count - 1) * width
        var value = 0
        for i in 0..<width { value = value << 8 | data.u8(start + i) }
        return (value >> innerBits, value & (1 << innerBits - 1))
    }
}

/// 把 CTFont 报出来的轴取值换算成 -1...1 的规范化坐标（2.14 定点），含 avar 的重映射
enum VariationCoordinates {
    static func normalized(axes values: [UInt32: Double], fvar: FontData, avar: FontData) -> [Int] {
        let axisArray = fvar.from(fvar.u16(4)), axisCount = fvar.u16(8), axisSize = fvar.u16(10)
        guard axisCount > 0, axisSize >= 20 else { return [] }
        var coordinates = (0..<axisCount).map { axis -> Int in
            let record = axis * axisSize
            let minimum = Float(axisArray.i32(record + 4)) / 65536
            let standard = Float(axisArray.i32(record + 8)) / 65536
            let maximum = Float(axisArray.i32(record + 12)) / 65536
            guard let wanted = values[UInt32(axisArray.u32(record))] else { return 0 }
            let value = min(max(Float(wanted), min(minimum, standard)), max(maximum, standard))
            if value == standard { return 0 }
            let normalized = value < standard ? (value - standard) / (standard - minimum) : (value - standard) / (maximum - standard)
            return Int((normalized * 65536).rounded())
        }
        applyAxisMaps(avar, &coordinates)
        return coordinates.map { ($0 + 2) >> 2 }
    }

    private static func applyAxisMaps(_ avar: FontData, _ coordinates: inout [Int]) {
        guard !avar.isEmpty else { return }
        let axisCount = avar.u16(6)
        var cursor = 8
        for axis in 0..<axisCount {
            let count = avar.u16(cursor)
            if axis < coordinates.count {
                let map = (0..<count).map { (Float(avar.i16(cursor + 2 + $0 * 4)) / 16384, Float(avar.i16(cursor + 4 + $0 * 4)) / 16384) }
                coordinates[axis] = Int((remap(Float(coordinates[axis]) / 65536, map) * 65536).rounded())
            }
            cursor += 2 + count * 4
        }
        guard avar.u16(0) >= 2 else { return }
        let indexMap = VariationIndexMap(data: avar.table32(cursor)), store = VariationStore(avar.table32(cursor + 4))
        let shortCoordinates = coordinates.map { ($0 + 2) >> 2 }
        coordinates = coordinates.enumerated().map { axis, value in
            let entry = indexMap.index(of: axis)
            let delta = store.delta(outer: entry.outer, inner: entry.inner, coordinates: shortCoordinates) * 4
            return min(max(value + Int(delta.rounded()), -65536), 65536)
        }
    }

    /// 分段线性映射。苹果的字体（苹方）里会有重复的端点，取舍规则跟着 HarfBuzz 走
    private static func remap(_ value: Float, _ map: [(from: Float, to: Float)]) -> Float {
        guard map.count >= 2 else { return map.isEmpty ? value : value - map[0].from + map[0].to }
        var start = 0, end = map.count
        if map[start].from == -1, map[start].to == -1, map[start + 1].from == -1 { start += 1 }
        if map[end - 1].from == 1, map[end - 1].to == 1, map[end - 2].from == 1 { end -= 1 }
        if let first = (start..<end).first(where: { map[$0].from == value }) {
            var last = first
            while last + 1 < end, map[last + 1].from == value { last += 1 }
            if first == last { return map[first].to }
            if first + 2 == last { return map[first + 1].to }
            if value < 0 { return map[last].to }
            if value > 0 { return map[first].to }
            return abs(map[first].to) < abs(map[last].to) ? map[first].to : map[last].to
        }
        let next = (start..<end).first { value < map[$0].from } ?? end
        if next == 0 { return value - map[0].from + map[0].to }
        if next == end { return value - map[end - 1].from + map[end - 1].to }
        let before = map[next - 1], after = map[next]
        return before.to + (after.to - before.to) * (value - before.from) / (after.from - before.from)
    }
}
