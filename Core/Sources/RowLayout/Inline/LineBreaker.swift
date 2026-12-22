import Basics

/// 一行里的一个条目：可能只占条目的一部分文字
struct LineItem {
    let index: Int
    var start: Int
    var end: Int
    var width = LayoutUnit.zero
    var shape: ShapedText?
    var canBreakAfter = false
    var mayBreakInside = false
    /// 整段都是悬在行尾的空白
    var isOnlySpaces = false
    /// 双向文字重排时按段落方向放的行尾空白
    var isBidiTrailingSpaces = false
    /// 断在软连字符上时行尾补的连字符，宽度已经算进 width
    var hyphen: ShapedText?
    var showsHyphen = false
}

/// 把一段内容折成若干行，照搬 Blink 的 LineBreaker 里 `pre-wrap` + `break-all` + `overflow-wrap: break-word` 用得到的部分。
/// 看着绕的地方（先放再退、空格单独成条）都是为了折行点和它逐字一致。
struct LineBreaker {
    struct Line {
        var items: [LineItem] = []
        var isLast = false
    }

    private enum State { case adding, overflowing, trailing, done }
    private enum Trailing { case leading, none, preserved, unknown }
    private struct Position { var item = 0, offset = 0 }

    private let paragraph: InlineParagraph
    private let opportunities: BreakOpportunities
    /// 放得下的上限比容器宽多 1/64 像素，抵消宽度向上取整的误差
    private let limit: LayoutUnit

    private var current = Position()
    private var lineStart = Position()
    private var line: [LineItem] = []
    private var position = LayoutUnit.zero
    private var state = State.adding
    private var trailing = Trailing.leading
    private var breaksAnywhere = false
    private var isLast = false
    private var hyphenIndex: Int?

    init(_ paragraph: InlineParagraph, width: LayoutUnit) {
        self.paragraph = paragraph
        opportunities = BreakOpportunities(paragraph.text)
        limit = width + LayoutUnit(raw: 1)
    }

    static func lines(of paragraph: InlineParagraph, width: LayoutUnit) -> [Line] {
        var breaker = LineBreaker(paragraph, width: width)
        var lines: [Line] = []
        repeat { lines.append(breaker.nextLine()) } while lines.last?.isLast == false
        return lines
    }

    /// 不折行的内容，或者一行就放得下：每个条目原样放上去
    static func singleLine(of paragraph: InlineParagraph, width: LayoutUnit) -> Line? {
        var total = LayoutUnit.zero
        for item in paragraph.items { total += naturalWidth(of: item, in: paragraph) }
        guard !paragraph.wraps || total <= width + LayoutUnit(raw: 1) else { return nil }
        var line = Line(isLast: true)
        line.items.reserveCapacity(paragraph.items.count)
        for (index, item) in paragraph.items.enumerated() {
            line.items.append(LineItem(index: index, start: item.start, end: item.end, width: naturalWidth(of: item, in: paragraph), shape: item.shape))
        }
        if paragraph.isBidi && endsWithSpaces(line.items, paragraph) { splitTrailingSpaces(&line.items, paragraph) }
        return line
    }

    private static func naturalWidth(of item: InlineParagraph.Item, in paragraph: InlineParagraph) -> LayoutUnit {
        if case .box(let width) = paragraph.contents[item.node] { return width }
        return item.shape?.snappedWidth ?? .zero
    }

    // MARK: - 一行

    private mutating func nextLine() -> Line {
        lineStart = current
        line = []
        position = .zero
        breaksAnywhere = false
        hyphenIndex = nil
        isLast = false
        opportunities.mode = .breakAll
        opportunities.beginLine(at: current.offset)
        breakLine()
        if let hyphenIndex { line[hyphenIndex].showsHyphen = true }
        returnTrailingOpenTags()
        if paragraph.isBidi {
            let hasSpaces = trailing == .unknown ? LineBreaker.endsWithSpaces(line, paragraph) : trailing == .preserved
            if hasSpaces { LineBreaker.splitTrailingSpaces(&line, paragraph) }
        }
        return Line(items: line, isLast: isLast)
    }

    private var isAtEnd: Bool { current.item >= paragraph.items.count }
    private var fits: Bool { position <= limit }

    private mutating func breakLine() {
        state = .adding
        trailing = .leading
        while state != .done {
            if isAtEnd {
                if state == .adding && !fits {
                    handleOverflow()
                    if !isAtEnd { continue }
                }
                removeHyphen()
                isLast = true
                return
            }
            if state == .overflowing, line.last?.canBreakAfter == true { state = .trailing }
            let item = paragraph.items[current.item]
            switch item.kind {
            case .text: add(text: item)
            case .open: add(item); advance(past: item)
            case .close: add(closeTag: item)
            case .breakOpportunity:
                add(item)
                line[line.count - 1].canBreakAfter = true
                advance(past: item)
            case .box:
                if state == .trailing { return }
                add(box: item)
            }
        }
    }

    private mutating func add(_ item: InlineParagraph.Item, end: Int? = nil) {
        line.append(LineItem(index: current.item, start: current.offset, end: end ?? item.end))
    }

    private mutating func advance(past item: InlineParagraph.Item) { current = Position(item: current.item + 1, offset: item.end) }

    private mutating func advance(past result: LineItem) {
        current = Position(item: result.end == paragraph.items[result.index].end ? result.index + 1 : result.index, offset: result.end)
    }

    // MARK: - 各种条目

    private mutating func add(text item: InlineParagraph.Item) {
        if state == .trailing { return addTrailingSpaces(item) }
        if state == .adding && !fits {
            if BreakOpportunities.isSpace(paragraph.text[current.offset]) {
                addTrailingSpaces(item)
                if state != .done { state = .adding; return }
            }
            return handleOverflow()
        }
        removeHyphen()
        add(item)
        let index = line.count - 1
        let available = limit - position
        let isSuccess = breakText(index, available: available, availableWithHyphen: available)
        position += line[index].width
        advance(past: line[index])
        if isSuccess {
            if line[index].end < item.end { addTrailingSpaces(item) }
            return
        }
        guard line[index].shape != nil else { return handleOverflow() }
        if line[index].isOnlySpaces {
            state = .trailing
            if BreakOpportunities.isSpace(paragraph.text[line[index].end - 1]) { rewind(to: index) }
            return
        }
        if state == .overflowing {
            if line[index].canBreakAfter { state = .trailing }
            return
        }
        // 全是空格的话先别急着退，后面的条目也许还能跟着悬在行尾
        if paragraph.text[line[index].start..<line[index].end].allSatisfy(BreakOpportunities.isSpace) { return }
        handleOverflow()
    }

    private mutating func add(closeTag item: InlineParagraph.Item) {
        add(item)
        advance(past: item)
        guard line.count > 1 else { return }
        let last = line.count - 1
        if line[last - 1].canBreakAfter {
            line[last].canBreakAfter = true
            line[last - 1].canBreakAfter = false
            return
        }
        let text = paragraph.text
        line[last].canBreakAfter = item.end < text.count && BreakOpportunities.isSpace(text[item.end])
            && item.end > 0 && BreakOpportunities.isSpace(text[item.end - 1])
            && !(current.item < paragraph.items.count && paragraph.items[current.item].kind == .open)
    }

    private mutating func add(box item: InlineParagraph.Item) {
        if state == .adding && !fits { return handleOverflow() }
        removeHyphen()
        add(item)
        line[line.count - 1].width = LineBreaker.naturalWidth(of: item, in: paragraph)
        line[line.count - 1].canBreakAfter = true
        position += line[line.count - 1].width
        trailing = .none
        advance(past: item)
    }

    /// 一行放满之后，接着的空格悬在行尾，不挤到下一行
    private mutating func addTrailingSpaces(_ item: InlineParagraph.Item) {
        let text = paragraph.text
        var end = current.offset
        while end < item.end && BreakOpportunities.isHangable(text[end]) { end += 1 }
        if end == current.offset {
            if BreakOpportunities.isHangable(text[end - 1]) { trailing = .preserved }
            state = .done
            return
        }
        add(item, end: end)
        let index = line.count - 1
        line[index].isOnlySpaces = true
        line[index].isBidiTrailingSpaces = true
        line[index].shape = truncated(item, from: line[index].start, to: end)
        line[index].width = line[index].shape?.snappedWidth ?? .zero
        position += line[index].width
        line[index].canBreakAfter = end < text.count && !BreakOpportunities.isHangable(text[end])
        current.offset = end
        trailing = .preserved
        if end < item.end { state = .done; return }
        current.item += 1
        state = .trailing
    }

    /// 取条目里的一截；行尾要精确而断口又不安全时，把断口前那一小截重新整形
    private func truncated(_ item: InlineParagraph.Item, from start: Int, to end: Int) -> ShapedText? {
        guard let shape = item.shape else { return nil }
        guard end < item.end || start > item.start, paragraph.needsAccurateEnd(item.node) else { return shape.slice(start, end) }
        let safe = shape.previousSafe(from: end)
        if safe == end || safe <= start { return shape.slice(start, end) }
        return ShapedText.joined([shape.slice(start, safe), reshape(item, safe, end, .none)])
    }

    private func reshape(_ item: InlineParagraph.Item, _ start: Int, _ end: Int, _ edge: LineEdge) -> ShapedText {
        paragraph.font(of: item.node)!.shape(paragraph.text, start, end, isRTL: item.isRTL, edge: edge)
    }

    // MARK: - 在文字里断开

    /// 把第 index 个条目断到 available 以内，返回放没放下
    private mutating func breakText(_ index: Int, available: LayoutUnit, availableWithHyphen: LayoutUnit) -> Bool {
        let item = paragraph.items[line[index].index]
        guard let shape = item.shape else { return true }
        var breaker = ShapingLineBreaker(shape: shape, opportunities: opportunities,
                                         reshape: { [self] in reshape(item, $0, $1, $2) }, lineStart: lineStart.offset)
        breaker.skipsReshapeAtSpace = !paragraph.needsAccurateEnd(item.node)
        breaker.givesUpOnOverflow = !breaksAnywhere
        var available = available
        while true {
            guard let result = breaker.line(from: line[index].start, available: max(available, .zero)) else {
                line[index].width = availableWithHyphen + LayoutUnit(1)
                line[index].end = item.end
                return false
            }
            line[index].width = result.shape.snappedWidth
            if result.isHyphenated {
                let width = line[index].width
                let hyphenWidth = addHyphen(at: index)
                let room = availableWithHyphen - width
                if !result.overflows && width <= available && room >= .zero && hyphenWidth > room {
                    available -= hyphenWidth
                    removeHyphen(keepingPosition: true)
                    continue
                }
            }
            line[index].end = result.end
            line[index].isOnlySpaces = result.isOnlySpaces
            line[index].isBidiTrailingSpaces = result.isOnlySpaces
            line[index].shape = result.shape
            if result.end < item.end {
                line[index].canBreakAfter = true
                trailing = breaksAnywhere ? .unknown : .none
            } else {
                line[index].canBreakAfter = canBreak(after: line[index].index)
                trailing = .unknown
            }
            line[index].mayBreakInside = !result.overflows
            return line[index].width <= availableWithHyphen
        }
    }

    /// 整个文字条目之后能不能断
    private func canBreak(after index: Int) -> Bool {
        // 后面紧跟着行内块：前后总能断，哪怕挨着不换行空格
        for next in paragraph.items[(index + 1)...] {
            if next.kind == .box { return true }
            if next.end > next.start { break }
        }
        return opportunities.isBreakable(paragraph.items[index].end)
    }

    // MARK: - 放不下

    private mutating func handleOverflow() {
        let hyphenBefore = hyphenIndex
        removeHyphen()
        var excess = position - limit
        var breakBefore = 0
        var index = line.count
        while index > 0 {
            index -= 1
            if index < line.count - 1 && line[index].canBreakAfter {
                if excess <= .zero {
                    position = limit + excess
                    return keepTrailing(from: index + 1)
                }
                breakBefore = index + 1
            }
            excess -= line[index].width
            if excess > .zero { continue }
            guard paragraph.items[line[index].index].kind == .text, excess < .zero, line[index].mayBreakInside else { continue }

            // 去掉这个条目就放得下了：试着只留一部分
            let before = line[index]
            let available = -excess
            let shorter = before.width - LayoutUnit(1)
            if shorter <= .zero { continue }
            _ = breakText(index, available: min(available, shorter), availableWithHyphen: available)
            let result = line[index]
            if result.canBreakAfter && result.width <= available && result.end < before.end {
                if index + 1 == line.count {
                    position = limit + excess + result.width
                    current = Position(item: result.index, offset: result.end)
                    return addTrailingSpaces(paragraph.items[result.index])
                }
                state = .trailing
                return rewind(to: index + 1)
            }
            if hyphenIndex != nil { removeHyphen(keepingPosition: true) }
            line[index] = before
        }

        if !breaksAnywhere {
            // 整行没有合法断点：这一行从头来过，任何两个字之间都能断
            breaksAnywhere = true
            opportunities.mode = .anywhere
            state = .adding
            if !line.isEmpty { rewind(to: 0) }
            return
        }
        if let hyphenBefore, hyphenBefore < line.count { position += addHyphen(at: hyphenBefore) }
        if breakBefore > 0 { return keepTrailing(from: breakBefore) }
        state = line.last?.canBreakAfter == true ? .trailing : .overflowing
    }

    /// 断在第 end 个条目之前，但紧跟着的空格和收尾标签仍留在这一行
    private mutating func keepTrailing(from end: Int) {
        var end = end
        var openTags = 0
        var index = end
        while index < line.count {
            let result = line[index]
            switch paragraph.items[result.index].kind {
            case .text:
                if result.shape != nil || !breaksAnywhere, BreakOpportunities.isSpace(paragraph.text[result.start]) {
                    if result.shape != nil, paragraph.text[(result.start + 1)..<result.end].allSatisfy(BreakOpportunities.isSpace) { index += 1; continue }
                    state = .trailing
                    return rewind(to: index)
                }
            case .breakOpportunity:
                index += 1
                continue
            case .open:
                // 开标签后面跟着空格才算这一行的，先记下最外层的位置
                if openTags == 0 { end = index }
                openTags += 1
                index += 1
                continue
            case .close:
                if openTags > 0 { openTags -= 1 }
                index += 1
                continue
            case .box: break
            }
            state = .done
            return rewind(to: openTags > 0 ? end : index)
        }
        if openTags > 0 {
            state = .done
            return rewind(to: end)
        }
        trailing = .unknown
        position = totalWidth
        state = .done
        if isAtEnd { isLast = true }
    }

    private var totalWidth: LayoutUnit { line.reduce(.zero) { $0 + $1.width } }

    /// 只留前 count 个条目，从它们后面继续
    private mutating func rewind(to count: Int) {
        if count > 0 {
            advance(past: line[count - 1])
            trailing = .unknown
        } else {
            current = lineStart
            trailing = .leading
        }
        line.removeSubrange(count...)
        if let hyphenIndex, hyphenIndex >= count { self.hyphenIndex = nil }
        if hyphenIndex == nil { restoreHyphen() }
        position = totalWidth
    }

    /// 行尾的开标签属于下一行
    private mutating func returnTrailingOpenTags() {
        guard let last = line.lastIndex(where: { paragraph.items[$0.index].kind != .open }), last + 1 < line.count else { return }
        let next = Position(item: line[last + 1].index, offset: line[last + 1].start)
        rewind(to: last + 1)
        current = next
    }

    private static func endsWithSpaces(_ line: [LineItem], _ paragraph: InlineParagraph) -> Bool {
        for result in line.reversed() {
            switch paragraph.items[result.index].kind {
            case .open, .close: continue
            case .text:
                if result.end == result.start { continue }
                return BreakOpportunities.isHangable(paragraph.text[result.end - 1])
            case .breakOpportunity: return true
            case .box: return false
            }
        }
        return false
    }

    // MARK: - 行尾连字符

    @discardableResult private mutating func addHyphen(at index: Int) -> LayoutUnit {
        hyphenIndex = index
        if line[index].hyphen == nil { line[index].hyphen = paragraph.font(of: paragraph.items[line[index].index].node)?.hyphen }
        let width = line[index].hyphen?.snappedWidth ?? .zero
        line[index].width += width
        return width
    }

    /// 后面还有内容，之前补上的连字符不要了
    private mutating func removeHyphen(keepingPosition: Bool = false) {
        guard let index = hyphenIndex else { return }
        let width = line[index].hyphen?.snappedWidth ?? .zero
        line[index].width -= width
        if !keepingPosition { position -= width }
        hyphenIndex = nil
    }

    private mutating func restoreHyphen() {
        for index in line.indices.reversed() {
            if line[index].hyphen != nil { addHyphen(at: index); return }
            let kind = paragraph.items[line[index].index].kind
            if kind == .text || kind == .box { return }
        }
    }

    // MARK: - 双向文字

    /// 行尾的空白一律按段落方向放。空白和文字在同一个条目里、而条目方向又不同的，要拆开
    private static func splitTrailingSpaces(_ line: inout [LineItem], _ paragraph: InlineParagraph) {
        for index in line.indices.reversed() {
            let item = paragraph.items[line[index].index]
            if line[index].isBidiTrailingSpaces || item.kind == .open || item.kind == .close { continue }
            guard item.kind == .text || item.kind == .breakOpportunity else { return }
            let start = line[index].start, end = line[index].end
            if start == end { line[index].isBidiTrailingSpaces = true; continue }
            var split = end
            while split > start && (BreakOpportunities.isSpace(paragraph.text[split - 1]) || BidiParagraph.isWhitespace(paragraph.text[split - 1])) { split -= 1 }
            if split == start { line[index].isBidiTrailingSpaces = true; continue }
            if split < end && item.level != 0, let shape = line[index].shape {
                let width = line[index].width
                var spaces = LineItem(index: line[index].index, start: split, end: end, shape: shape.slice(split, end), isBidiTrailingSpaces: true)
                line[index].end = split
                line[index].shape = shape.slice(start, split)
                line[index].width = line[index].shape!.snappedWidth
                spaces.width = width - line[index].width
                line.insert(spaces, at: index + 1)
            }
            return
        }
    }
}
