/// 拼逻辑行、查找时要从画面上取的东西。行号从 0 数，0 是回滚区里最旧的一行；内容以已经画出来的那一帧为准。
public protocol LogicalLineSource {
    var rowCount: Int { get }
    /// 这一行是上一行折下来的（软换行）
    func isWrapped(row: Int) -> Bool
    /// 行文本：这一行看得见的文字；空行是空数组
    func text(ofRow row: Int) -> [UInt16]
    /// 引擎里这一行的内容，即 translateToString(true)：保留程序写过的行尾空格，去掉没写过的格子
    func signature(ofRow row: Int) -> [UInt16]
    /// 行的身份：回滚区从头上丢掉几行之后行号会变，身份不变；整屏重建之后身份要换新
    func identity(ofRow row: Int) -> Int
}

/// 一行里的一段文字，下标是行文本的 UTF-16 下标
public struct RowSpan: Equatable {
    public var row: Int
    public var range: Range<Int>

    public init(row: Int, range: Range<Int>) {
        self.row = row
        self.range = range
    }
}

/// 逻辑行：软折行的几个网格行接成的一条。长网址、长命令会折成几行，查找和链接都在它上面做。
public struct LogicalLine: Equatable {
    public struct Part: Equatable {
        public let row: Int
        /// 这一行的文字在 text 里从哪开始
        public let start: Int
        /// 行文本的长度，不含补上的行尾空格
        public let length: Int
    }

    public let parts: [Part]
    public let text: [UInt16]

    /// row 所在的那条逻辑行
    public init(containing row: Int, in source: some LogicalLineSource) {
        var first = row
        while first > 0, source.isWrapped(row: first) { first -= 1 }
        var last = row
        while last + 1 < source.rowCount, source.isWrapped(row: last + 1) { last += 1 }

        var parts: [Part] = []
        var text: [UInt16] = []
        for index in first...last {
            let rowText = source.text(ofRow: index)
            parts.append(Part(row: index, start: text.count, length: rowText.count))
            text += rowText
            if index < last { text += Self.softWrapTail(signature: source.signature(ofRow: index), textLength: rowText.count) }
        }
        self.parts = parts
        self.text = text
    }

    /// 接下一行之前要补上的行尾空格。画行的时候行尾空格是不画的，直接接上会把两个单词粘在一起；
    /// 宽字整体换到下一行时留下的最后一格没写过东西，不能补。
    public static func softWrapTail(signature: [UInt16], textLength: Int) -> ArraySlice<UInt16> {
        signature.dropFirst(textLength)
    }

    /// 逻辑行里的一段落在哪些网格行上
    public func spans(of range: Range<Int>) -> [RowSpan] {
        // 一条能折成几万行、有几万处命中，每处都从头找就太慢了：先跳到第一个沾得上的
        var low = 0, high = parts.count
        while low < high {
            let middle = (low + high) / 2
            if parts[middle].start + parts[middle].length <= range.lowerBound { low = middle + 1 } else { high = middle }
        }
        return parts[low...].prefix { $0.start < range.upperBound }.compactMap { part in
            let from = max(0, range.lowerBound - part.start)
            let to = min(part.length, range.upperBound - part.start)
            return to > from ? RowSpan(row: part.row, range: from..<to) : nil
        }
    }

    /// 某个网格行的第 offset 个字符在 text 里的下标；这一行不在这条逻辑行里时返回 nil
    public func index(row: Int, offset: Int) -> Int? {
        parts.first { $0.row == row }.map { $0.start + offset }
    }
}
