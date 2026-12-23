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
        // 还没配对的右括号有几个。先数好，往回退的时候减：每退一个都重数的话，后面跟着几万个括号就要好几秒
        var unmatchedParentheses = 0, unmatchedBrackets = 0
        for unit in text[range] where unit < 0x80 {
            switch Unicode.Scalar(UInt8(unit)) {
            case "(": unmatchedParentheses -= 1
            case ")": unmatchedParentheses += 1
            case "[": unmatchedBrackets -= 1
            case "]": unmatchedBrackets += 1
            default: break
            }
        }
        var end = range.upperBound
        while end > range.lowerBound {
            switch text[end - 1] {
            case UInt16(ascii: "."), UInt16(ascii: ","), UInt16(ascii: ";"), UInt16(ascii: ":"), UInt16(ascii: "!"), UInt16(ascii: "?"): break
            case UInt16(ascii: ")") where unmatchedParentheses > 0: unmatchedParentheses -= 1
            case UInt16(ascii: "]") where unmatchedBrackets > 0: unmatchedBrackets -= 1
            default: return range.lowerBound..<end
            }
            end -= 1
        }
        return range.lowerBound..<end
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
}
