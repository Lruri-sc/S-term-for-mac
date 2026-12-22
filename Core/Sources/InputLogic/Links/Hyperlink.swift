/// 程序自己标的超链接（OSC 8）
public enum Hyperlink {
    /// 从指针所在的列往两边找，同一个链接连续占了哪几列。linkID 给出某一列的链接编号，0 表示没有链接。
    public static func columns(around column: Int, columnCount: Int, linkID: (Int) -> Int) -> ClosedRange<Int> {
        let id = linkID(column)
        var first = column
        var last = column
        while first > 0, linkID(first - 1) == id { first -= 1 }
        while last + 1 < columnCount, linkID(last + 1) == id { last += 1 }
        return first...last
    }
}
