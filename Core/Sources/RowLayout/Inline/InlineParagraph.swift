import Basics

/// 排版用的一个字体：字体列表、字号、粗斜、字距都定下来之后的样子。长度都是设备像素
protocol InlineFont: AnyObject {
    var size: Double { get }
    /// 主字体的上下伸展，各自四舍五入到整像素。行盒只看它，回退字体不算
    var ascent: Int { get }
    var descent: Int { get }
    /// 空格的宽度，含字距。选区越过行尾时多盖这么宽
    var spaceWidth: Double { get }
    /// 把 text 的 [start, end) 整形；两边的文字只当上下文（阿拉伯字母的写法要看左右接着什么）
    func shape(_ text: [UInt16], _ start: Int, _ end: Int, isRTL: Bool, edge: LineEdge) -> ShapedText
    /// 断在软连字符上时，行尾补的那个连字符
    var hyphen: ShapedText { get }
}

/// 折行时重新整形的一小截挨着行的哪一头：全角标点挤压的规则跟着变
enum LineEdge {
    case none
    /// 行首：不管上一行末尾是什么标点
    case start
    /// 行尾：最后的全角收尾标点收窄成半个字
    case trimmedEnd
}

/// 一个块里的行内内容：流式行、锚定行里的一段、符号格各是一个。
/// 内容先铺成一整段文字，再切成 Blink 那样的条目，字体相同的相邻文字一起整形（字距和连字能跨过 span）。
final class InlineParagraph {
    enum Content {
        /// needsAccurateEnd：行尾的装饰线、底色要精确停在最后一个字后面，不能省掉行尾的重新整形
        case text([UInt16], font: InlineFont, isSpan: Bool, needsAccurateEnd: Bool)
        /// 宽度已知的行内块
        case box(width: LayoutUnit)
    }

    struct Item {
        enum Kind { case text, open, close, breakOpportunity, box }
        let kind: Kind
        /// 在整段文字里的范围。行内块占一个 U+FFFC，开关标签不占
        let start: Int
        let end: Int
        /// 第几个 Content
        let node: Int
        var level: UInt8 = 0
        var shape: ShapedText?
        var isRTL: Bool { level & 1 != 0 }
    }

    let contents: [Content]
    let text: [UInt16]
    /// 每个 Content 的文字从整段文字的哪里开始
    let nodeStarts: [Int]
    private(set) var items: [Item]
    let wraps: Bool
    let isBidi: Bool
    /// 行首那串空格后面 Blink 会插一个零宽断点，这之后的下标都比原文多 1。没插就是 nil
    let breakAfterLeadingSpaces: Int?

    init(_ contents: [Content], wraps: Bool) {
        self.contents = contents
        self.wraps = wraps
        var text: [UInt16] = []
        var items: [Item] = []
        var starts: [Int] = []
        var leadingBreak: Int?
        items.reserveCapacity(contents.count * 3)
        starts.reserveCapacity(contents.count)
        for (node, content) in contents.enumerated() {
            starts.append(text.count)
            switch content {
            case .text(let characters, _, let isSpan, _):
                if isSpan { items.append(Item(kind: .open, start: text.count, end: text.count, node: node)) }
                var from = 0
                if wraps, text.isEmpty, characters.first == 0x20 {
                    from = characters.firstIndex { $0 != 0x20 } ?? characters.count
                    items.append(Item(kind: .text, start: 0, end: from, node: node))
                    text.append(contentsOf: characters[..<from])
                    items.append(Item(kind: .breakOpportunity, start: from, end: from + 1, node: node))
                    text.append(0x200b)
                    leadingBreak = from
                }
                // 零宽不连字从它自己开始另起一条，前后的字距才断得开
                while from < characters.count {
                    var to = from + 1
                    while to < characters.count && characters[to] != 0x200c { to += 1 }
                    items.append(Item(kind: .text, start: text.count, end: text.count + to - from, node: node))
                    text.append(contentsOf: characters[from..<to])
                    from = to
                }
                if isSpan { items.append(Item(kind: .close, start: text.count, end: text.count, node: node)) }
            case .box:
                items.append(Item(kind: .box, start: text.count, end: text.count + 1, node: node))
                text.append(0xfffc)
            }
        }
        self.text = text
        nodeStarts = starts
        breakAfterLeadingSpaces = leadingBreak
        if let runs = BidiParagraph.levelRuns(of: text) {
            isBidi = true
            self.items = InlineParagraph.split(items, at: runs)
        } else {
            isBidi = false
            self.items = items
        }
        shape()
    }

    /// 这段文字要不要切成条目才能排对：混着从右到左的字，或者有零宽不连字
    static func needsItems(_ text: [UInt16]) -> Bool {
        text.contains { $0 >= 0x590 && ($0 == 0x200c || BidiParagraph.mayAffectDirection($0)) }
    }

    /// 原文下标（某个节点里的第几个 UTF-16 单元）换成整段文字里的下标。
    /// 正好落在插入的零宽断点上时算到断点后面，除非后面已经没有这个节点的字了
    func paragraphOffset(node: Int, offset: Int) -> Int {
        let position = nodeStarts[node] + offset
        guard node == 0, let gap = breakAfterLeadingSpaces, position > gap || (position == gap && nodeLength(0) > gap) else { return position }
        return position + 1
    }

    /// 反过来
    func nodeOffset(node: Int, paragraphOffset: Int) -> Int {
        let offset = paragraphOffset - nodeStarts[node]
        guard node == 0, let gap = breakAfterLeadingSpaces, paragraphOffset > gap else { return offset }
        return offset - 1
    }

    func nodeLength(_ node: Int) -> Int {
        switch contents[node] {
        case .text(let characters, _, _, _): return characters.count
        case .box: return 1
        }
    }

    func font(of node: Int) -> InlineFont? {
        if case .text(_, let font, _, _) = contents[node] { return font }
        return nil
    }

    func needsAccurateEnd(_ node: Int) -> Bool {
        if case .text(_, _, _, let accurate) = contents[node] { return accurate }
        return false
    }

    // MARK: - 整形

    private func shape() {
        var index = 0
        while index < items.count {
            let first = items[index]
            guard first.kind == .text, let font = font(of: first.node) else { index += 1; continue }
            // 往后找能一起整形的：隔着 span 的开关没关系，换字体、换方向、行内块、零宽断点会断开
            var last = index
            var next = index + 1
            scan: while next < items.count {
                let item = items[next]
                switch item.kind {
                case .open, .close: break
                case .text:
                    if item.level & 1 != first.level & 1 || self.font(of: item.node) !== font || text[item.start] == 0x200c { break scan }
                    last = next
                case .breakOpportunity, .box: break scan
                }
                next += 1
            }
            let shaped = font.shape(text, first.start, items[last].end, isRTL: first.isRTL, edge: .none)
            for i in index...last where items[i].kind == .text { items[i].shape = shaped.slice(items[i].start, items[i].end) }
            index = last + 1
        }
    }

    // MARK: - 双向文字

    /// 按方向分段把条目切开。runs 是从小到大、首尾相接的
    private static func split(_ items: [Item], at runs: [(end: Int, level: UInt8)]) -> [Item] {
        var out: [Item] = []
        out.reserveCapacity(items.count + runs.count)
        var run = 0
        for item in items {
            var start = item.start
            while run < runs.count - 1 && runs[run].end <= start { run += 1 }
            repeat {
                let end = item.kind == .text ? min(item.end, runs[run].end) : item.end
                out.append(Item(kind: item.kind, start: start, end: end, node: item.node, level: runs[run].level))
                start = end
                if start < item.end { run += 1 }
            } while start < item.end
        }
        return out
    }
}
