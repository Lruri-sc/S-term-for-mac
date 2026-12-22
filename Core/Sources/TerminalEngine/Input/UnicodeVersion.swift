/// 一个 Unicode 版本的字符宽度（IUnicodeVersionProvider）。具体的表在 UnicodeV6 / UnicodeV11 里。
final class UnicodeVersion {
    let name: String
    /// 基本平面直接查表
    private let table: UnsafeMutablePointer<UInt8>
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

    deinit {
        table.deallocate()
    }

    @inline(__always)
    func wcwidth(_ num: UInt32) -> UInt32 {
        if num < 65536 { return UInt32(table[Int(num)]) }
        if bisearch(num, highCombining) { return 0 }
        if bisearch(num, highWide) { return 2 }
        return 1
    }

    /// 字符宽度，以及它是不是该并进前一个字符。结果的编码见 UnicodeService
    @inline(__always)
    func charProperties(_ codepoint: UInt32, _ preceding: UInt32) -> UInt32 {
        var width = wcwidth(codepoint)
        var shouldJoin = width == 0 && preceding != 0
        if shouldJoin {
            let oldWidth = UnicodeService.extractWidth(preceding)
            if oldWidth == 0 {
                shouldJoin = false
            } else if oldWidth > width {
                width = oldWidth
            }
        }
        return UnicodeService.createPropertyValue(0, width, shouldJoin)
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
