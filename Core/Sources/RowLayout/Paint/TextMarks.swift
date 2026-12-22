import Basics

/// 一个文本节点上叠着的东西：查找命中、悬停的链接、选区。范围都是块内文字的下标
struct TextMarks {
    enum Highlight: CaseIterable {
        case match, activeMatch, link

        /// 配色和浏览器的页内查找一致；链接只加一条下划线
        var background: RGBA? {
            switch self {
            case .match: return RGBA(rgb: 0xffff00)
            case .activeMatch: return RGBA(rgb: 0xff9632)
            case .link: return nil
            }
        }
        var foreground: RGBA? { self == .link ? nil : .black }
    }

    /// 选区在这个节点里的起止；nil = 从更早的节点延续过来 / 延续到更后面的节点
    struct Selection { var start: Int?; var end: Int? }

    /// 从下往上叠的顺序；同一种的互不重叠
    private(set) var highlights: [(kind: Highlight, range: Range<Int>)] = []
    var selection: Selection?

    var isEmpty: Bool { highlights.isEmpty && selection == nil }

    /// 同一种高亮有重叠就并成一段（首尾相接的不并），线才不会在重叠的地方断开
    mutating func highlight(_ kind: Highlight, _ ranges: [Range<Int>]) {
        var merged: [Range<Int>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound < last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        highlights += merged.map { (kind, $0) }
    }
}

/// 选区落在一截文字里的部分
struct SelectedPart {
    var range: Range<Int>
    /// 选区越过了这一行的末尾，后面要多垫一格
    var extendsLine: Bool

    /// isLastInLine：这截文字后面就是换行的地方（行尾，或者块的末尾）
    init?(_ selection: TextMarks.Selection, in fragment: InlineLayout.Fragment, isLastInLine: Bool) {
        // 补出来的连字符跟着它前面那个软连字符走：那个字选中了，它就整个选中
        let start = fragment.isHyphen ? fragment.start - 1 : fragment.start, end = fragment.end
        let lower = selection.start.map { max(start, min(end, $0)) } ?? start
        let upper = selection.end.map { max(start, min(end, $0)) } ?? end
        guard lower < upper else { return nil }
        range = fragment.isHyphen ? fragment.start..<fragment.end : lower..<upper
        extendsLine = isLastInLine && (selection.start ?? start) <= end && end < (selection.end ?? .max)
    }
}
