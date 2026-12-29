/// 一个 Unicode 版本的字符宽度（IUnicodeVersionProvider）。具体的表在 UnicodeV6 / UnicodeV11 / UnicodeEmoji 里。
final class UnicodeVersion {
    let name: String
    /// 基本平面直接查表：宽度，加上 `EmojiRole` << 2
    private let table: UnsafeMutablePointer<UInt8>
    /// U+1F000 到 U+1FAFF，emoji 都在这一段。只有 emoji 那一版有
    private var emojiTable: UnsafeMutablePointer<UInt8>?
    private static let emojiPlane: Range<UInt32> = 0x1F000..<0x1FB00
    var joinsEmoji: Bool { emojiTable != nil }
    private let highCombining: [ClosedRange<UInt32>]
    private let highWide: [ClosedRange<UInt32>]

    /// bmpRules 按顺序套用，后面的盖过前面的；没提到的可打印字符宽 1，控制字符宽 0
    init(name: String, bmpRules: [(width: UInt8, ranges: [ClosedRange<UInt32>])],
         highCombining: [ClosedRange<UInt32>], highWide: [ClosedRange<UInt32>]) {
        self.name = name
        self.highCombining = highCombining
        self.highWide = highWide
        table = .allocate(capacity: 65536)
        table.initialize(repeating: 1, count: 65536)
        for (width, ranges) in [(0, [0...31, 0x7F...0x9F])] + bmpRules {
            for range in ranges {
                (table + Int(range.lowerBound)).update(repeating: width, count: range.count)
            }
        }
    }

    /// 在 `base` 上加 emoji：`wide` 里的占两列；`roles` 说明码点在 emoji 里的作用，也是后面的盖过前面的
    init(_ base: UnicodeVersion, name: String, wide: [ClosedRange<UInt32>], roles: [(EmojiRole, [ClosedRange<UInt32>])]) {
        self.name = name
        highCombining = base.highCombining
        highWide = base.highWide
        table = .allocate(capacity: 65536)
        table.initialize(from: base.table, count: 65536)
        let emojiTable = UnsafeMutablePointer<UInt8>.allocate(capacity: UnicodeVersion.emojiPlane.count)
        for (index, code) in UnicodeVersion.emojiPlane.enumerated() { (emojiTable + index).initialize(to: UInt8(base.wcwidth(code))) }
        self.emojiTable = emojiTable
        func entry(_ code: UInt32) -> UnsafeMutablePointer<UInt8> {
            code < 65536 ? table + Int(code) : emojiTable + Int(code - UnicodeVersion.emojiPlane.lowerBound)
        }
        for code in wide.joined() { entry(code).pointee = 2 }
        for (role, ranges) in roles {
            for code in ranges.joined() { entry(code).pointee = entry(code).pointee & 3 | role.rawValue << 2 }
        }
    }

    deinit {
        table.deallocate()
        emojiTable?.deallocate()
    }

    @inline(__always)
    func wcwidth(_ num: UInt32) -> UInt32 { entry(num) & 3 }

    /// 宽度，加上 `EmojiRole` << 2
    @inline(__always)
    private func entry(_ num: UInt32) -> UInt32 {
        if num < 65536 { return UInt32(table[Int(num)]) }
        if let emojiTable, UnicodeVersion.emojiPlane.contains(num) { return UInt32(emojiTable[Int(num - UnicodeVersion.emojiPlane.lowerBound)]) }
        if bisearch(num, highCombining) { return 0 }
        if bisearch(num, highWide) { return 2 }
        return 1
    }

    /// 字符宽度，以及它是不是该并进前一个字符。结果的编码见 UnicodeService
    @inline(__always)
    func charProperties(_ codepoint: UInt32, _ preceding: UInt32) -> UInt32 {
        let entry = entry(codepoint)
        var width = entry & 3
        var state = UInt32(0)
        // 两边都和 emoji 无关的（v6、v11 里全是这样），照原版的规则
        if entry > 3 || preceding > 7 {
            let role = EmojiRole(rawValue: UInt8(entry >> 2)) ?? .plain, before = EmojiState(rawValue: preceding >> 3 & 7) ?? .plain
            if let after = before.completed(by: role) { return UnicodeService.createPropertyValue(after.rawValue, 2, true) }
            state = before.next(role, joins: width == 0).rawValue
        }
        var shouldJoin = width == 0 && preceding != 0
        if shouldJoin {
            let oldWidth = UnicodeService.extractWidth(preceding)
            if oldWidth == 0 {
                shouldJoin = false
            } else if oldWidth > width {
                width = oldWidth
            }
        }
        return UnicodeService.createPropertyValue(state, width, shouldJoin)
    }
}

private func bisearch(_ ucs: UInt32, _ data: [ClosedRange<UInt32>]) -> Bool {
    var min = 0
    var max = data.count - 1
    if ucs < data[0].lowerBound || ucs > data[max].upperBound { return false }
    while max >= min {
        let mid = (min + max) >> 1
        if ucs > data[mid].upperBound {
            min = mid + 1
        } else if ucs < data[mid].lowerBound {
            max = mid - 1
        } else {
            return true
        }
    }
    return false
}
