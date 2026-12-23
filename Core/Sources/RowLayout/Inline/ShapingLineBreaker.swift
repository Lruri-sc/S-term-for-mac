import Basics

/// 在一段整形好的文字里找折行点，并把断口附近不能直接切开的字形重新整形。
/// 照搬 Blink 的 ShapingLineBreaker：先按宽度估出能放到哪，再往回找合法断点，断口不安全就重排那一小截再量。
struct ShapingLineBreaker {
    struct Result {
        var shape: ShapedText
        var end: Int
        /// 一个断点都放不下
        var overflows = false
        var isHyphenated = false
        /// 行首就是空格，整段都是悬在行尾的空白
        var isOnlySpaces = false
    }

    /// 可以断开的位置；这个断点前面是空白时，记下空白从哪开始
    private struct Opportunity { var offset: Int; var contentEnd: Int? }

    let shape: ShapedText
    let opportunities: BreakOpportunities
    /// 重新整形 [start, end)
    let reshape: (_ start: Int, _ end: Int, LineEdge) -> ShapedText
    let lineStart: Int
    /// 断点前是空格时不重新整形行尾：空格的字距看不见
    var skipsReshapeAtSpace = false
    /// 放不下时直接返回 nil，由调用方换一种断法
    var givesUpOnOverflow = false

    private var text: [UInt16] { opportunities.text }

    func line(from start: Int, available: LayoutUnit) -> Result? {
        let rangeStart = shape.start, rangeEnd = shape.end
        if start == rangeStart && available >= shape.snappedWidth && shape.isStartSafe { return finished(shape, rangeEnd) }

        var available = available
        let startPosition = shape.position(of: start)
        var head: ShapedText?
        let firstSafe = start != 0 && start == lineStart ? shape.nextSafe(from: start) : start
        if firstSafe != start {
            let reshaped = reshape(start, firstSafe, .start)
            let old = flip(shape.position(of: firstSafe) - startPosition)
            available = max(available + (old - LayoutUnit.ceil(Double(reshaped.width))), .zero)
            head = reshaped
        }
        let endPosition = startPosition + flip(available)
        var candidate = shape.offset(at: endPosition)

        // 行尾的全角收尾标点收窄以后说不定放得下
        var tail: ShapedText?
        var lastSafe = 0
        if candidate < rangeEnd, FullwidthPunctuation.mayTrimAtLineEnd(text[candidate]), opportunities.isBreakable(candidate + 1) {
            lastSafe = shape.previousSafe(from: candidate)
            let trimmed = reshape(lastSafe, candidate + 1, .trimmedEnd)
            let before = flip(shape.position(of: lastSafe) - startPosition)
            if Float(before.double) + trimmed.width <= Float(available.double) { candidate += 1; tail = trimmed }
        }
        if candidate >= rangeEnd { return finished(toEnd(start, head, firstSafe), rangeEnd) }
        candidate = max(candidate, start)

        var overflows = false
        var opportunity: Opportunity
        if !BreakOpportunities.isHangable(text[candidate]) {
            opportunity = previous(candidate, start)
            overflows = opportunity.offset <= start
            if overflows {
                if givesUpOnOverflow { return nil }
                opportunity = next(max(candidate, start + 1), rangeEnd)
            }
        } else {
            opportunity = next(max(candidate, start + 1), rangeEnd)
            if opportunity.offset > candidate && (opportunity.contentEnd ?? Int.max) > candidate {
                let earlier = previous(candidate, start)
                if earlier.offset > start {
                    opportunity = earlier
                } else {
                    overflows = true
                    if givesUpOnOverflow { return nil }
                }
            }
            if let contentEnd = opportunity.contentEnd, contentEnd <= start {
                let end = min(rangeEnd, opportunity.offset)
                return Result(shape: shape.slice(start, end), end: end, overflows: overflows, isOnlySpaces: true)
            }
        }

        var reshapesTail = tail == nil
        if opportunity.offset >= rangeEnd {
            if overflows { return finished(toEnd(start, head, firstSafe), rangeEnd, overflows: true) }
            // 断点在这段文字之外：放得下整段，末尾不是断口
            opportunity.offset = rangeEnd
            reshapesTail = false
            if let contentEnd = opportunity.contentEnd, rangeEnd < contentEnd { opportunity.contentEnd = nil }
            if BreakOpportunities.isHangable(text[rangeEnd - 1]) { opportunity.contentEnd = contentEnd(before: rangeEnd) }
        }
        if skipsReshapeAtSpace && reshapesTail { reshapesTail = !BreakOpportunities.isHangable(text[opportunity.offset - 1]) }
        if let contentEnd = opportunity.contentEnd { opportunity.offset = max(start + 1, contentEnd) }

        if firstSafe >= opportunity.offset {
            return finished(reshape(start, opportunity.offset, .start), opportunity.offset, overflows: overflows)
        }

        if reshapesTail {
            var failures = 0
            while true {
                if let contentEnd = opportunity.contentEnd { opportunity.offset = max(start + 1, contentEnd) }
                lastSafe = shape.previousSafe(from: opportunity.offset)
                if lastSafe >= opportunity.offset { break }
                if lastSafe < firstSafe { lastSafe = start; head = nil }
                let reshaped = reshape(lastSafe, opportunity.offset, .none)
                tail = reshaped
                if overflows { break }
                if reshaped.width <= Float(flip(endPosition - shape.position(of: lastSafe)).double) { break }
                // 重新整形后反而放不下，退到前一个断点。平常退一两步就够了；
                // 一个字上堆了成千个记号时，得一次退一半，不然每一步都要把它们全部重新整形
                tail = nil
                failures += 1
                opportunity = previous(failures < 16 ? opportunity.offset - 1 : start + (opportunity.offset - start) / 2, start)
                if opportunity.offset > start { continue }
                overflows = true
                opportunity = previous(candidate, start)
                if opportunity.offset <= start {
                    opportunity = next(max(candidate, start + 1), rangeEnd)
                    if opportunity.offset >= rangeEnd { return finished(toEnd(start, head, firstSafe), rangeEnd, overflows: true) }
                }
            }
        }
        if tail == nil { lastSafe = opportunity.offset }

        var parts: [ShapedText] = []
        if let head { parts.append(head) }
        if lastSafe > firstSafe { parts.append(shape.slice(firstSafe, lastSafe)) }
        if let tail { parts.append(tail) }
        return finished(ShapedText.joined(parts), opportunity.offset, overflows: overflows)
    }

    // MARK: - 小工具

    private func flip(_ value: LayoutUnit) -> LayoutUnit { shape.isRTL ? -value : value }

    private func finished(_ shape: ShapedText, _ end: Int, overflows: Bool = false) -> Result {
        Result(shape: shape, end: end, overflows: overflows, isHyphenated: text[end - 1] == 0xad)
    }

    private func toEnd(_ start: Int, _ head: ShapedText?, _ firstSafe: Int) -> ShapedText {
        guard let head else { return shape.slice(start, shape.end) }
        return firstSafe >= shape.end ? head : ShapedText.joined([head, shape.slice(firstSafe, shape.end)])
    }

    private func next(_ offset: Int, _ end: Int) -> Opportunity {
        let found = opportunities.next(from: offset, end: end)
        return Opportunity(offset: found, contentEnd: contentEnd(before: found))
    }

    private func previous(_ offset: Int, _ start: Int) -> Opportunity {
        let found = opportunities.previous(from: offset, start: start)
        return Opportunity(offset: found, contentEnd: contentEnd(before: found))
    }

    /// 断点前面那串空白从哪开始；断点前不是空白就是 nil
    private func contentEnd(before offset: Int) -> Int? {
        guard offset > 0, BreakOpportunities.isHangable(text[offset - 1]) else { return nil }
        var end = offset - 1
        while end > 0 && BreakOpportunities.isHangable(text[end - 1]) { end -= 1 }
        return end
    }
}

/// 全角标点在行尾可以只占半个字宽（text-spacing-trim 的初始行为）
enum FullwidthPunctuation {
    static func mayTrimAtLineEnd(_ c: UInt16) -> Bool {
        guard c >= 0x2018 && (c <= 0x301f || (c >= 0xff08 && c <= 0xff60)) else { return false }
        if c == 0x2019 || c == 0x201d { return true }
        guard (c >= 0x3000 && c <= 0x303f) || c >= 0xff00 else { return false }
        return Unicode.Scalar(c)?.properties.generalCategory == .closePunctuation
    }
}
