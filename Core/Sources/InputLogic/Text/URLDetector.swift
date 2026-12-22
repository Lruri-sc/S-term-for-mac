/// 在输出的文字里认网址
public enum URLDetector {
    private static let schemes = [utf16("https://"), utf16("http://")]

    /// 压着 index 那个字符的网址在 text 里的范围；没有就是 nil。text 一般是 LogicalLine.text。
    public static func url(at index: Int, in text: [UInt16]) -> Range<Int>? {
        var position = 0
        while let match = nextMatch(in: text, from: position), match.lowerBound <= index {
            let url = trimmed(match, in: text)
            if index < url.upperBound { return url }
            position = match.upperBound
        }
        return nil
    }

    /// 去掉句子里跟在网址后面的标点和没配对的右括号
    static func trimmed(_ range: Range<Int>, in text: [UInt16]) -> Range<Int> {
        var url = text[range]
        while let last = url.last {
            switch last {
            case UInt16(ascii: "."), UInt16(ascii: ","), UInt16(ascii: ";"), UInt16(ascii: ":"), UInt16(ascii: "!"), UInt16(ascii: "?"): break
            case UInt16(ascii: ")") where count("(", in: url) < count(")", in: url): break
            case UInt16(ascii: "]") where count("[", in: url) < count("]", in: url): break
            default: return url.indices
            }
            url.removeLast()
        }
        return url.indices
    }

    /// 从 position 往后第一处 /https?:\/\/[^\s<>"'`{}|\\^\u0000-\u001f\u007f]+/
    private static func nextMatch(in text: [UInt16], from position: Int) -> Range<Int>? {
        var start = position
        while let found = text[start...].firstIndex(of: UInt16(ascii: "h")) {
            start = found
            for scheme in schemes where text[start...].starts(with: scheme) {
                let body = start + scheme.count
                let end = text[body...].firstIndex { !isURLCharacter($0) } ?? text.count
                if end > body { return start..<end }
            }
            start += 1
        }
        return nil
    }

    private static func isURLCharacter(_ unit: UInt16) -> Bool {
        guard !unit.isJSWhitespace, !unit.isASCIIControl else { return false }
        guard unit < 0x80 else { return true }
        switch Unicode.Scalar(UInt8(unit)) {
        case "<", ">", "\"", "'", "`", "{", "}", "|", "\\", "^": return false
        default: return true
        }
    }

    private static func count(_ character: Unicode.Scalar, in text: ArraySlice<UInt16>) -> Int {
        let unit = UInt16(ascii: character)
        return text.reduce(0) { $1 == unit ? $0 + 1 : $0 }
    }
}
