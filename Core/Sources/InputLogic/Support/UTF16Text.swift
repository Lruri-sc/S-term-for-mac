// 文本一律是 UTF-16 码元数组 [UInt16]，下标和原版 JS 的字符串下标一一对应。

func utf16(_ text: String) -> [UInt16] { Array(text.utf16) }

extension UInt16 {
    init(ascii scalar: Unicode.Scalar) { self = UInt16(UInt8(ascii: scalar)) }

    /// JS 正则的 \s 和 trim() 认的空白（两者是同一个集合）。和 Unicode 的 White_Space 不一样：
    /// 多了 U+FEFF、少了 U+0085，所以不能用 Character.isWhitespace。
    var isJSWhitespace: Bool {
        switch self {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: return true
        default: return false
        }
    }

    var isASCIIControl: Bool { self <= 0x1F || self == 0x7F }
}

extension BidirectionalCollection where Element == UInt16, SubSequence == ArraySlice<UInt16> {
    /// JS 的 trim()
    var jsTrimmed: ArraySlice<UInt16> {
        guard let first = firstIndex(where: { !$0.isJSWhitespace }), let last = lastIndex(where: { !$0.isJSWhitespace }) else { return [] }
        return self[first...last]
    }
}

extension Array where Element == UInt16 {
    /// 从 index 开始的那个码点和它占几个码元。孤立的代理项单独算一个码点，和带 u 标志的正则一样。
    func codePoint(at index: Int) -> (value: UInt32, length: Int) {
        let lead = self[index]
        guard UTF16.isLeadSurrogate(lead), index + 1 < count, UTF16.isTrailSurrogate(self[index + 1]) else { return (UInt32(lead), 1) }
        return (0x10000 + ((UInt32(lead) - 0xD800) << 10) + (UInt32(self[index + 1]) - 0xDC00), 2)
    }
}
