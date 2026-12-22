import CICU

/// 查找框里的字 → 匹配器。等价于 new RegExp(RegExp.escape(query), 'giu')：按字面量、不分大小写、不重叠。
///
/// 直接在原文下标上比，不先整串转小写：İ 转小写会变成两个码点，后面的下标就全错了。
public struct FindPattern {
    /// 原串的长度（UTF-16 码元）。原版把每处命中都当成这么长。
    public let length: Int
    private let folded: [UInt32]

    /// 空串返回 nil
    public init?(_ query: [UInt16]) {
        guard !query.isEmpty else { return nil }
        length = query.count
        var folded: [UInt32] = []
        var index = 0
        while index < query.count {
            let (value, width) = query.codePoint(at: index)
            folded.append(Self.fold(value))
            index += width
        }
        self.folded = folded
    }

    /// 每处命中的起点，从左到右
    public func matches(in text: [UInt16]) -> [Int] {
        var found: [Int] = []
        var index = 0
        while index < text.count {
            let (value, width) = text.codePoint(at: index)
            if Self.fold(value) == folded[0], let end = endOfMatch(in: text, afterFirst: index + width) {
                found.append(index)
                index = end
            } else {
                index += width
            }
        }
        return found
    }

    /// 第一个码点已经对上了，从 index 往后比剩下的；全对上时返回这处命中的终点
    private func endOfMatch(in text: [UInt16], afterFirst index: Int) -> Int? {
        var index = index
        for expected in folded.dropFirst() {
            guard index < text.count else { return nil }
            let (value, width) = text.codePoint(at: index)
            guard Self.fold(value) == expected else { return nil }
            index += width
        }
        return index
    }

    /// 带 iu 标志的正则用的是简单大小写折叠（一个码点折成一个码点）
    private static func fold(_ codePoint: UInt32) -> UInt32 {
        if codePoint < 0x80 { return (0x41...0x5A).contains(codePoint) ? codePoint + 0x20 : codePoint }
        return UInt32(bitPattern: u_foldCase(Int32(bitPattern: codePoint), 0))
    }
}
