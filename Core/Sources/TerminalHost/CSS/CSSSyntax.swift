import Foundation

/// 配好括号的记号（css-syntax-3 的 component value）。转义已经解开。
indirect enum CSSComponentValue {
    case whitespace
    case comma
    case ident(String)
    case string(String)
    case hash(String)
    case number(Double)
    case percentage(Double)
    case dimension(Double, unit: String)
    case delimiter(Unicode.Scalar)
    /// 函数名已转成小写
    case function(String, [CSSComponentValue])
    case parentheses([CSSComponentValue])
}

/// 把一段 CSS 值切成记号，规则照 css-syntax-3（和 Blink 的 CSSTokenizer 一致）。
struct CSSSyntax {
    private let scalars: [Unicode.Scalar]
    private var position = 0

    /// 出现哪种值里都不会有的东西（断行的字符串、配不上的右括号、方括号、花括号……）时为 nil
    static func components(of text: String) -> [CSSComponentValue]? {
        var syntax = CSSSyntax(text)
        return syntax.readComponents()
    }

    private init(_ text: String) {
        scalars = text.unicodeScalars.map { $0 == "\0" ? "\u{FFFD}" : $0 }
    }

    // MARK: 配括号

    /// 括号嵌套的上限。只为了不让一段乱写的配置把调用栈用光，正常写法差得很远
    private static let maximumNesting = 256

    private mutating func readComponents() -> [CSSComponentValue]? {
        var open: [(function: String?, contents: [CSSComponentValue])] = [(nil, [])]

        func closeInnermost() {
            let block = open.removeLast()
            let value = block.function.map { CSSComponentValue.function($0, block.contents) } ?? .parentheses(block.contents)
            open[open.count - 1].contents.append(value)
        }

        while let scalar = peek() {
            switch scalar {
            case "(":
                position += 1
                open.append((nil, []))
            case ")":
                guard open.count > 1 else { return nil }
                position += 1
                closeInnermost()
            case "[", "]", "{", "}":
                return nil
            case "/" where peek(1) == "*":
                skipComment()
            default:
                if startsIdentifier(at: 0), !startsNumber() {
                    let name = readName()
                    if peek() == "(" {
                        position += 1
                        open.append((CSSSyntax.lowercased(name), []))
                    } else {
                        open[open.count - 1].contents.append(.ident(name))
                    }
                } else {
                    guard let value = readSimpleValue(scalar) else { return nil }
                    open[open.count - 1].contents.append(value)
                }
            }
            if open.count > CSSSyntax.maximumNesting { return nil }
        }
        // 到末尾还没闭合的括号自动补上
        while open.count > 1 { closeInnermost() }
        return open[0].contents
    }

    private mutating func readSimpleValue(_ scalar: Unicode.Scalar) -> CSSComponentValue? {
        if CSSSyntax.isWhitespace(scalar) {
            while let next = peek(), CSSSyntax.isWhitespace(next) { position += 1 }
            return .whitespace
        }
        if startsNumber() { return readNumeric() }
        if scalar == "\"" || scalar == "'" { return readString() }
        position += 1
        if scalar == "," { return .comma }
        if scalar == "#", let next = peek(), CSSSyntax.isNamePart(next) || startsEscape(at: 0) { return .hash(readName()) }
        return .delimiter(scalar)
    }

    // MARK: 各种记号

    private mutating func readNumeric() -> CSSComponentValue {
        let start = position
        if peek() == "+" || peek() == "-" { position += 1 }
        skipDigits()
        if peek() == ".", isDigit(at: 1) {
            position += 1
            skipDigits()
        }
        if peek() == "e" || peek() == "E" {
            let signed = peek(1) == "+" || peek(1) == "-"
            if isDigit(at: signed ? 2 : 1) {
                position += signed ? 2 : 1
                skipDigits()
            }
        }
        let limit = Double(Float.greatestFiniteMagnitude)
        let value = max(-limit, min(limit, JSText.decimal(scalars[start..<position])))
        if peek() == "%" {
            position += 1
            return .percentage(value)
        }
        return startsIdentifier(at: 0) ? .dimension(value, unit: CSSSyntax.lowercased(readName())) : .number(value)
    }

    private mutating func readString() -> CSSComponentValue? {
        let quote = peek()
        position += 1
        var text = String.UnicodeScalarView()
        while let scalar = peek() {
            position += 1
            if scalar == quote { break }
            if CSSSyntax.isNewline(scalar) { return nil }
            guard scalar == "\\" else {
                text.append(scalar)
                continue
            }
            guard let escaped = peek() else { break }
            if CSSSyntax.isNewline(escaped) {
                skipOneWhitespace()
            } else {
                text.append(readEscape())
            }
        }
        return .string(String(text))
    }

    private mutating func readName() -> String {
        var name = String.UnicodeScalarView()
        while let scalar = peek() {
            if CSSSyntax.isNamePart(scalar) {
                position += 1
                name.append(scalar)
            } else if startsEscape(at: 0) {
                position += 1
                name.append(readEscape())
            } else {
                break
            }
        }
        return String(name)
    }

    /// 反斜杠已经读掉了
    private mutating func readEscape() -> Unicode.Scalar {
        guard let first = peek() else { return "\u{FFFD}" }
        position += 1
        guard var value = CSSSyntax.hexValue(first) else { return first }
        for _ in 0..<5 {
            guard let digit = peek().flatMap(CSSSyntax.hexValue) else { break }
            position += 1
            value = value << 4 | digit
        }
        skipOneWhitespace()
        return value == 0 ? "\u{FFFD}" : Unicode.Scalar(value) ?? "\u{FFFD}"
    }

    // MARK: 往前看

    private func peek(_ offset: Int = 0) -> Unicode.Scalar? {
        position + offset < scalars.count ? scalars[position + offset] : nil
    }

    private func isDigit(at offset: Int) -> Bool { peek(offset).map(JSText.isDigit) ?? false }

    private func startsNumber() -> Bool {
        let signed = peek() == "+" || peek() == "-" ? 1 : 0
        return isDigit(at: signed) || (peek(signed) == "." && isDigit(at: signed + 1))
    }

    private func startsIdentifier(at offset: Int) -> Bool {
        guard let scalar = peek(offset) else { return false }
        if scalar == "-" {
            guard let next = peek(offset + 1) else { return false }
            return next == "-" || CSSSyntax.isNameStart(next) || startsEscape(at: offset + 1)
        }
        return CSSSyntax.isNameStart(scalar) || startsEscape(at: offset)
    }

    private func startsEscape(at offset: Int) -> Bool {
        peek(offset) == "\\" && !(peek(offset + 1).map(CSSSyntax.isNewline) ?? false)
    }

    // MARK: 跳过

    private mutating func skipDigits() {
        while isDigit(at: 0) { position += 1 }
    }

    private mutating func skipOneWhitespace() {
        guard let scalar = peek(), CSSSyntax.isWhitespace(scalar) else { return }
        position += scalar == "\r" && peek(1) == "\n" ? 2 : 1
    }

    private mutating func skipComment() {
        position += 2
        while let scalar = peek() {
            position += 1
            if scalar == "*", peek() == "/" {
                position += 1
                return
            }
        }
    }

    // MARK: 字符分类

    /// 关键字、函数名、单位不分大小写，但只折叠 ASCII（`K` 的全角、开尔文符号之类不能算）
    static func lowercased(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 >= 0x41 && $0 <= 0x5A }) else { return text }
        return String(decoding: text.utf8.map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 0x20 : $0 }, as: UTF8.self)
    }

    private static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || scalar == "\t" || isNewline(scalar)
    }

    private static func isNewline(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\n" || scalar == "\r" || scalar == "\u{0C}"
    }

    private static func isNameStart(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "_": return true
        default: return scalar.value >= 0x80
        }
    }

    private static func isNamePart(_ scalar: Unicode.Scalar) -> Bool {
        isNameStart(scalar) || JSText.isDigit(scalar) || scalar == "-"
    }

    private static func hexValue(_ scalar: Unicode.Scalar) -> UInt32? {
        scalar.isASCII ? Character(scalar).hexDigitValue.map(UInt32.init) : nil
    }
}
