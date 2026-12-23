// OpenType / AAT 目录下的规则移植自 HarfBuzz 14.2.1（Chrome 152 用的版本）。
// HarfBuzz is licensed under the "Old MIT" license; its copyright holders and the full text are in https://github.com/harfbuzz/harfbuzz/blob/main/COPYING

/// 字体表里的一段只读数据（大端）。
/// 越界一律读出 0：坏字体不该让程序崩，HarfBuzz 对越界的偏移也是当成空表处理。
/// 内存由 `FontTables` 持有，这里只是视图。
struct FontData {
    let base: UnsafePointer<UInt8>
    let count: Int

    static let empty = FontData(base: UnsafePointer(UnsafeMutablePointer<UInt8>.allocate(capacity: 1)), count: 0)

    @inline(__always) var isEmpty: Bool { count == 0 }

    @inline(__always) func u8(_ offset: Int) -> Int {
        offset >= 0 && offset < count ? Int(base[offset]) : 0
    }

    @inline(__always) func u16(_ offset: Int) -> Int {
        offset >= 0 && offset + 2 <= count ? Int(base[offset]) << 8 | Int(base[offset + 1]) : 0
    }

    @inline(__always) func i16(_ offset: Int) -> Int {
        Int(Int16(truncatingIfNeeded: u16(offset)))
    }

    @inline(__always) func u32(_ offset: Int) -> Int {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        return Int(base[offset]) << 24 | Int(base[offset + 1]) << 16 | Int(base[offset + 2]) << 8 | Int(base[offset + 3])
    }

    @inline(__always) func i32(_ offset: Int) -> Int {
        Int(Int32(truncatingIfNeeded: u32(offset)))
    }

    /// 从 offset 到末尾
    @inline(__always) func from(_ offset: Int) -> FontData {
        offset >= 0 && offset < count ? FontData(base: base + offset, count: count - offset) : .empty
    }

    /// 从 offset 起最多 length 字节
    @inline(__always) func from(_ offset: Int, length: Int) -> FontData {
        guard offset >= 0, offset < count, length > 0 else { return .empty }
        return FontData(base: base + offset, count: min(length, count - offset))
    }

    /// 这个位置上的 16 / 32 位偏移指向的子表；偏移为 0 表示没有
    @inline(__always) func table16(_ offset: Int) -> FontData {
        let target = u16(offset)
        return target == 0 ? .empty : from(target)
    }

    @inline(__always) func table32(_ offset: Int) -> FontData {
        let target = u32(offset)
        return target == 0 ? .empty : from(target)
    }
}

/// 四字符标签
func tag(_ text: StaticString) -> UInt32 {
    text.withUTF8Buffer { bytes in
        var value: UInt32 = 0
        for i in 0..<4 { value = value << 8 | UInt32(i < bytes.count ? bytes[i] : 0x20) }
        return value
    }
}

/// 覆盖表里有几条，只算表里真有的
func coverageCount(_ coverage: FontData) -> Int {
    guard coverage.count >= 4 else { return 0 }
    switch coverage.u16(0) {
    case 1: return min(coverage.u16(2), (coverage.count - 4) / 2)
    case 2: return min(coverage.u16(2), (coverage.count - 4) / 6)
    default: return 0
    }
}

/// 覆盖表：返回字形的覆盖序号，没覆盖返回 -1
@inline(__always)
func coverageIndex(_ coverage: FontData, _ glyph: UInt32) -> Int {
    let glyph = Int(glyph)
    switch coverage.u16(0) {
    case 1:
        var low = 0, high = coverage.u16(2) - 1
        while low <= high {
            let middle = (low + high) >> 1
            let candidate = coverage.u16(4 + middle * 2)
            if glyph < candidate { high = middle - 1 } else if glyph > candidate { low = middle + 1 } else { return middle }
        }
    case 2:
        var low = 0, high = coverage.u16(2) - 1
        while low <= high {
            let middle = (low + high) >> 1
            let record = 4 + middle * 6
            if glyph < coverage.u16(record) {
                high = middle - 1
            } else if glyph > coverage.u16(record + 2) {
                low = middle + 1
            } else {
                return coverage.u16(record + 4) + glyph - coverage.u16(record)
            }
        }
    default:
        break
    }
    return -1
}

/// 类别定义表：没列出的字形是 0 类
@inline(__always)
func glyphClass(_ definition: FontData, _ glyph: UInt32) -> Int {
    let glyph = Int(glyph)
    switch definition.u16(0) {
    case 1:
        let index = glyph - definition.u16(2)
        return index >= 0 && index < definition.u16(4) ? definition.u16(6 + index * 2) : 0
    case 2:
        var low = 0, high = definition.u16(2) - 1
        while low <= high {
            let middle = (low + high) >> 1
            let record = 4 + middle * 6
            if glyph < definition.u16(record) {
                high = middle - 1
            } else if glyph > definition.u16(record + 2) {
                low = middle + 1
            } else {
                return definition.u16(record + 4)
            }
        }
    default:
        break
    }
    return 0
}

/// 字形集合的粗略摘要：说"没有"一定没有，说"有"不一定有。
/// 绝大多数查找表和当前这段文字毫无交集，先用它挡掉，省去逐字二分。
struct GlyphDigest {
    private var a: UInt64 = 0, b: UInt64 = 0, c: UInt64 = 0

    static let full: GlyphDigest = {
        var digest = GlyphDigest()
        digest.a = .max; digest.b = .max; digest.c = .max
        return digest
    }()

    @inline(__always) mutating func insert(_ glyph: UInt32) {
        a |= 1 << UInt64(glyph & 63)
        b |= 1 << UInt64((glyph >> 4) & 63)
        c |= 1 << UInt64((glyph >> 9) & 63)
    }

    mutating func insert(_ first: UInt32, through last: UInt32) {
        guard first <= last else { return }
        a |= GlyphDigest.span(first, last, 0)
        b |= GlyphDigest.span(first, last, 4)
        c |= GlyphDigest.span(first, last, 9)
    }

    private static func span(_ first: UInt32, _ last: UInt32, _ shift: UInt32) -> UInt64 {
        let low = first >> shift, high = last >> shift
        if high - low >= 63 { return .max }
        var mask: UInt64 = 0
        for value in low...high { mask |= 1 << UInt64(value & 63) }
        return mask
    }

    mutating func insert(coverage: FontData) {
        let count = coverageCount(coverage)
        switch coverage.u16(0) {
        case 1: for i in 0..<count { insert(UInt32(coverage.u16(4 + i * 2))) }
        case 2: for i in 0..<count { insert(UInt32(coverage.u16(4 + i * 6)), through: UInt32(coverage.u16(6 + i * 6))) }
        default: break
        }
    }

    mutating func formUnion(_ other: GlyphDigest) { a |= other.a; b |= other.b; c |= other.c }

    @inline(__always) func mayContain(_ glyph: UInt32) -> Bool {
        a & (1 << UInt64(glyph & 63)) != 0 && b & (1 << UInt64((glyph >> 4) & 63)) != 0 && c & (1 << UInt64((glyph >> 9) & 63)) != 0
    }

    @inline(__always) func mayIntersect(_ other: GlyphDigest) -> Bool { a & other.a != 0 && b & other.b != 0 && c & other.c != 0 }
}
