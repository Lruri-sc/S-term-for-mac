import CICU
import TextStack

/// 一段文字里的词界：双击选词、Option+方向键跳词都靠它。规则照 Blink 的 position_units_word.cc。
///
/// 选词直接用 ICU 的分词；跳词在它上面多一层：跳过一串标点和空格，停在有字的地方。
struct WordBoundaries {
    private let text: [UInt16]
    /// 从小到大，含开头和结尾
    private let boundaries: [Int]

    init(_ text: [UInt16]) {
        self.text = text
        var found = [0]
        text.withUnsafeBufferPointer { buffer in
            var status: Int32 = 0
            guard !buffer.isEmpty,
                  let iterator = ubrk_open(Int32(UBRK_WORD), TextLocale.current.identifier, buffer.baseAddress, Int32(buffer.count), &status) else { return }
            defer { ubrk_close(iterator) }
            var boundary = Int(ubrk_next(iterator))
            while boundary != UBRK_DONE {
                Self.splitAtDots(buffer, found[found.count - 1]..<boundary, into: &found)
                found.append(boundary)
                boundary = Int(ubrk_next(iterator))
            }
        }
        if found[found.count - 1] < text.count { found.append(text.count) }
        boundaries = found
    }

    private func boundary(before offset: Int) -> Int? {
        let index = firstIndex(notBefore: offset)
        return index > 0 ? boundaries[index - 1] : nil
    }

    private func boundary(after offset: Int) -> Int? {
        let index = firstIndex(notBefore: offset + 1)
        return index < boundaries.count ? boundaries[index] : nil
    }

    /// 第一个不小于 `offset` 的词界是第几个。跳词会一个接一个地问，要找得快
    private func firstIndex(notBefore offset: Int) -> Int {
        var low = 0, high = boundaries.count
        while low < high {
            let middle = (low + high) / 2
            if boundaries[middle] < offset { low = middle + 1 } else { high = middle }
        }
        return low
    }

    // MARK: 选词

    /// 正好压在词界上时算哪一边的词
    enum Side { case next, previous }

    func wordStart(at offset: Int, side: Side) -> Int { boundary(before: side == .next ? offset + 1 : offset) ?? 0 }
    func wordEnd(at offset: Int, side: Side) -> Int { boundary(after: side == .next ? offset : offset - 1) ?? text.count }

    // MARK: 跳词

    func nextWord(after offset: Int) -> Int {
        var runner = boundary(after: offset)
        while let position = runner, position < text.count {
            if Self.isPunctuation(text[position]) {
                if Self.isAlphanumeric(text[position - 1]) { return position }
            } else if Self.isVisible(text[position - 1]) {
                return position
            }
            runner = boundary(after: position)
        }
        return text.count
    }

    func previousWord(before offset: Int) -> Int {
        var punctuation: Int?
        var runner = boundary(before: offset)
        while let position = runner, position > 0 {
            if Self.isPunctuation(text[position]) {
                if Self.isAlphanumeric(text[position - 1]) { return position }
                punctuation = position
            } else {
                if let punctuation { return punctuation }
                if Self.isVisible(text[position]) { return position }
            }
            runner = boundary(before: position)
        }
        // 走到了开头：开头是标点或者能看见的字就停在这里，前面攒着的标点更靠前的话停在标点上
        if let punctuation, runner == 0, !text.isEmpty, !Self.isPunctuation(text[0]) { return punctuation }
        return 0
    }

    // MARK: 句点

    /// Chromium 改过 ICU 的分词规则：句点只连着数字，夹在字母中间时自己算一个词（foo.bar 是三个词，1.5 是一个）
    private static func splitAtDots(_ text: UnsafeBufferPointer<UInt16>, _ word: Range<Int>, into found: inout [Int]) {
        guard word.count > 1 else { return }
        for index in word where text[index] == 0x2E || text[index] == 0xFF0E {
            let before = text[word.lowerBound..<index].last { !isIgnorable($0) }
            let after = text[(index + 1)..<word.upperBound].first { !isIgnorable($0) }
            if let before, let after, wordBreak(before) == numeric, wordBreak(after) == numeric { continue }
            if index > found[found.count - 1] { found.append(index) }
            if index + 1 < word.upperBound { found.append(index + 1) }
        }
    }

    // UCHAR_WORD_BREAK 和它的几个取值，见 ICU 的 uchar.h
    private static let numeric: Int32 = 6
    private static func wordBreak(_ unit: UInt16) -> Int32 { u_getIntPropertyValue(Int32(unit), 0x1014) }
    /// 组合记号、格式符不影响两边的字连不连
    private static func isIgnorable(_ unit: UInt16) -> Bool { [2, 9].contains(wordBreak(unit)) }

    // MARK: 字的类别

    /// Blink 的 IsWordBoundary：标点、符号、代理对的半边（19...29 正好是 u_charType 里所有的标点和符号）
    private static func isPunctuation(_ unit: UInt16) -> Bool {
        isSurrogate(unit) || (19...29).contains(u_charType(Int32(unit)))
    }

    /// 字母和十进制数字
    private static func isAlphanumeric(_ unit: UInt16) -> Bool {
        let type = u_charType(Int32(unit))
        return (1...5).contains(type) || type == 9
    }

    /// Blink 的 IsWordBreak：看得见的字。控制符、格式符、没分配的码点不算
    private static func isVisible(_ unit: UInt16) -> Bool {
        if isSurrogate(unit) || unit == 0x0A || unit == 0x0D { return true }
        if unit == 0xA0 || unit == 0x20 || unit == 0x09 { return false }
        let type = u_charType(Int32(unit))
        return type != 0 && !(15...18).contains(type)
    }

    private static func isSurrogate(_ unit: UInt16) -> Bool { (0xD800...0xDFFF).contains(unit) }
}
