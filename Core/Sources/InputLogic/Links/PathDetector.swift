/// 输出里提到的一个文件。路径照原样，可能是相对的，可能以 ~ 开头
public struct FileReference: Equatable {
    public let path: String
    public let line: Int?
    public let column: Int?

    public init(path: String, line: Int? = nil, column: Int? = nil) {
        self.path = path
        self.line = line
        self.column = column
    }
}

/// 在输出的文字里认文件路径。文件名里可以有空格和标点，后面又常跟着冒号、行号、括号，光看文字分不清到哪儿为止，
/// 所以把指针周围说得通的断法都列出来，由外面去看哪个文件真的有。
public enum PathDetector {
    public struct Candidate: Equatable {
        public let file: FileReference
        /// 在 text 里的位置，连同后面的行号
        public let range: Range<Int>
    }

    /// 指针每一边最多看这么远、试这么多个断点
    private static let reach = 1024, breaksPerSide = 24

    /// 压着 index 那个字符的，长的在前。text 一般是 LogicalLine.text
    public static func candidates(at index: Int, in text: [UInt16]) -> [Candidate] {
        guard text.indices.contains(index), !isWall(text, index) else { return [] }
        var first = index, last = index + 1
        while first > 0, index - first < reach, !isWall(text, first - 1) { first -= 1 }
        while last < text.count, last - index < reach, !isWall(text, last) { last += 1 }
        let breaks = (first...last).filter { $0 == first || $0 == last || isBreak(text, $0) }
        let middle = breaks.firstIndex { $0 > index } ?? breaks.count
        let starts = breaks[max(0, middle - breaksPerSide)..<middle].filter { text[$0] != space }
        let ends = breaks[max(0, middle - breaksPerSide)..<min(breaks.count, middle + breaksPerSide)].filter { $0 > first && text[$0 - 1] != space }

        var found: [(path: Range<Int>, location: Location?)] = []
        for end in ends {
            // 指着行号也算指着这个文件
            let location = Location(at: end, in: text)
            guard index < end + (location?.length ?? 0) else { continue }
            found += starts.filter { $0 < end && text[$0..<end].contains(where: isWord) }.map { ($0..<end, location) }
        }
        return found.sorted { $0.path.count > $1.path.count }.flatMap { path, location in
            spellings(of: text[path]).map {
                Candidate(file: FileReference(path: $0, line: location?.line, column: location?.column), range: path.lowerBound..<path.upperBound + (location?.length ?? 0))
            }
        }
    }

    /// 同一段文字可能指的几个路径：照字面；转义过的（拖进终端的文件）；git diff 里前面多个 a/ 或 b/ 的；file:// 网址
    private static func spellings(of text: ArraySlice<UInt16>) -> [String] {
        let literal = String(decoding: text, as: UTF16.self)
        var all = [literal]
        if text.contains(backslash) {
            var isEscaping = false
            let plain = text.filter { unit in
                isEscaping = unit == backslash && !isEscaping
                return !isEscaping
            }
            all.append(String(decoding: plain, as: UTF16.self))
        }
        if ["a/", "b/", "c/", "i/", "o/", "w/"].contains(literal.prefix(2)) { all.append(String(literal.dropFirst(2))) }
        if let path = FileURL.path(of: literal) { all.append(path) }
        return all
    }

    // MARK: 断在哪儿

    private static let space = UInt16(ascii: " "), backslash = UInt16(ascii: "\\")
    private static let punctuation = Set(" '`()[]{}<>,:;=|*?&#@".utf16)

    /// 路径不会越过去的：控制字符、双引号、不换行空格（tree 用它缩进）、框线、提示符里的图标，还有连着的空格（ls 用它分栏）
    private static func isWall(_ text: [UInt16], _ index: Int) -> Bool {
        switch text[index] {
        case 0..<0x20, 0x7f, UInt16(ascii: "\""), 0xa0, 0x2500...0x259f, 0xe000...0xf8ff: return true
        case space: return index > 0 && text[index - 1] == space || index + 1 < text.count && text[index + 1] == space
        default: return false
        }
    }

    /// index 前面能不能断开：挨着标点，中文和英文相接，或者后面只剩句末的点
    private static func isBreak(_ text: [UInt16], _ index: Int) -> Bool {
        let before = text[index - 1], after = text[index]
        if isPunctuation(before) || isPunctuation(after) || isIdeographic(before) != isIdeographic(after) { return true }
        guard let next = (index..<min(index + 4, text.count)).first(where: { !".!".utf16.contains(text[$0]) }) else { return index + 4 > text.count }
        return next > index && (isWall(text, next) || isPunctuation(text[next]) || isIdeographic(text[next]))
    }

    private static func isPunctuation(_ unit: UInt16) -> Bool {
        switch unit {
        case 0..<0x80: return punctuation.contains(unit)
        case 0xb7, 0x2018...0x2026, 0x3000...0x303f, 0xff00...0xffef: return true
        default: return false
        }
    }

    /// 汉字、假名、谚文、emoji：和英文之间常常不加空格
    private static func isIdeographic(_ unit: UInt16) -> Bool {
        (0x3040...0x9fff).contains(unit) || (0xac00...0xdfff).contains(unit)
    }

    /// 字母或者数字。一个都没有的（/、..、--）不算路径
    private static func isWord(_ unit: UInt16) -> Bool {
        unit < 0x80 ? isDigit(unit) || (0x41...0x5a).contains(unit & ~0x20) : !isPunctuation(unit)
    }

    private static func isDigit(_ unit: UInt16) -> Bool { (0x30...0x39).contains(unit) }

    // MARK: 行号

    /// 跟在路径后面的行号和列号：`:12`、`:12:5`、`:12-20`、`(12)`、`(12,5)`、`#L12`
    private struct Location {
        let line: Int
        private(set) var column: Int?
        /// 占了几个码元。Python 写成 `", line 12`，和路径隔着引号，不算连在一起
        private(set) var length = 0

        init?(at start: Int, in text: [UInt16]) {
            var position = start
            func skip(_ literal: String) -> Bool {
                guard text[position...].starts(with: literal.utf16) else { return false }
                position += literal.utf16.count
                return true
            }
            func number() -> Int? {
                let digits = text[position...].prefix(8).prefix(while: isDigit), end = position + digits.count
                // 后面还连着字母的是别的东西
                guard 1...7 ~= digits.count, end == text.count || text[end] >= 0x80 || !isWord(text[end]) else { return nil }
                position = end
                return Int(String(decoding: digits, as: UTF16.self))
            }

            let isPython = skip("\", line "), isParenthesized = !isPython && skip("(")
            guard isPython || isParenthesized || skip(":") || skip("#L"), let line = number() else { return nil }
            self.line = line
            if isPython { return }
            length = position - start
            if let separator = [",", ":", "-"].first(where: skip) {
                if isParenthesized { _ = skip(" ") }
                if let second = number() {
                    if separator != "-" { column = second }
                    length = position - start
                }
            }
            if isParenthesized {
                guard skip(")") else { return nil }
                length = position - start
            }
        }
    }
}
