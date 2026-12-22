@testable import InputLogic

/// 已经画出来的几行，代替真正的终端画面
struct FakeScreen: LogicalLineSource {
    struct Row {
        var text: [UInt16]
        var signature: [UInt16]
        var isWrapped: Bool
        let identity: Int
    }

    private(set) var rows: [Row] = []
    private var nextIdentity = 0

    init() {}

    /// 每行一段文字；"↩" 开头的是上一行折下来的
    init(_ lines: [String]) {
        for line in lines {
            let isWrapped = line.hasPrefix("↩")
            append(utf16(isWrapped ? String(line.dropFirst()) : line), isWrapped: isWrapped)
        }
    }

    mutating func append(_ text: [UInt16], signature: [UInt16]? = nil, isWrapped: Bool) {
        rows.append(Row(text: text, signature: signature ?? text, isWrapped: isWrapped, identity: nextIdentity))
        nextIdentity += 1
    }

    mutating func dropOldest(_ count: Int) { rows.removeFirst(count) }

    var rowCount: Int { rows.count }
    func isWrapped(row: Int) -> Bool { rows[row].isWrapped }
    func text(ofRow row: Int) -> [UInt16] { rows[row].text }
    func signature(ofRow row: Int) -> [UInt16] { rows[row].signature }
    func identity(ofRow row: Int) -> Int { rows[row].identity }
}

/// 期望表里几段高亮的写法：行:起-止,行:起-止
func describe(_ spans: [RowSpan]) -> String {
    spans.map { "\($0.row):\($0.range.lowerBound)-\($0.range.upperBound)" }.joined(separator: ",")
}
