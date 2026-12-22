import Foundation

/// font-family 里的一项
enum FontFamily: Equatable {
    case named(String)
    case generic(GenericFamily)
}

/// 不带引号时才算数的关键字，不分大小写
enum GenericFamily: String, CaseIterable {
    case serif
    case sansSerif = "sans-serif"
    case cursive
    case fantasy
    case monospace
    case systemUI = "system-ui"
    case webkitBody = "-webkit-body"
    case math
}

/// 解析 CSS 的 font-family 值；有一项不合法就整条作废
enum FontFamilyList {
    static func parse(_ css: String) -> [FontFamily]? {
        var tokenizer = Tokenizer(css)
        var families: [FontFamily] = []
        while true {
            guard let family = family(&tokenizer) else { return nil }
            families.append(family)
            switch tokenizer.nextIgnoringSpace() {
            case .end: return families
            case .comma: continue
            default: return nil
            }
        }
    }

    private static func family(_ tokenizer: inout Tokenizer) -> FontFamily? {
        switch tokenizer.nextIgnoringSpace() {
        case let .string(name):
            return .named(name)
        case let .identifier(first):
            var words = [first]
            while true {
                let checkpoint = tokenizer
                guard case let .identifier(word) = tokenizer.nextIgnoringSpace() else {
                    tokenizer = checkpoint
                    break
                }
                words.append(word)
            }
            if words.count > 1 {
                // 关键字后面不能再跟别的词
                return genericKeyword(first) == nil ? .named(words.joined(separator: " ")) : nil
            }
            if let generic = genericKeyword(first) { return .generic(generic) }
            return reservedWords.contains(first.asciiLowercased) ? nil : .named(first)
        default:
            return nil
        }
    }

    private static func genericKeyword(_ word: String) -> GenericFamily? { GenericFamily(rawValue: word.asciiLowercased) }

    private static let reservedWords: Set<String> = ["inherit", "initial", "unset", "revert", "revert-layer", "default"]
}

/// 只认得 font-family 用得到的那几种 CSS 记号
private struct Tokenizer {
    enum Token {
        case string(String), identifier(String), comma, space, end, other
    }

    private let characters: [UInt32]
    private var position = 0

    init(_ css: String) {
        var characters: [UInt32] = []
        var previous: UInt32 = 0
        for scalar in css.unicodeScalars {
            switch scalar.value {
            case 0x0A where previous == 0x0D: break
            case 0x0C, 0x0D: characters.append(0x0A)
            case 0: characters.append(0xFFFD)
            default: characters.append(scalar.value)
            }
            previous = scalar.value
        }
        self.characters = characters
    }

    mutating func nextIgnoringSpace() -> Token {
        while true {
            let token = next()
            guard case .space = token else { return token }
        }
    }

    private func peek(_ offset: Int = 0) -> UInt32? { position + offset < characters.count ? characters[position + offset] : nil }

    private mutating func next() -> Token {
        guard let first = peek() else { return .end }
        if first == 0x2F, peek(1) == 0x2A {   // 注释
            position += 2
            while let c = peek(), !(c == 0x2A && peek(1) == 0x2F) { position += 1 }
            position = min(position + 2, characters.count)
            return .space
        }
        if Tokenizer.isSpace(first) {
            position += 1
            return .space
        }
        if first == 0x2C {
            position += 1
            return .comma
        }
        if first == 0x22 || first == 0x27 { return string(quote: first) }
        guard startsIdentifier() else { return .other }
        let name = identifier()
        return peek() == 0x28 ? .other : .identifier(name)   // 后面跟着括号就是函数
    }

    private mutating func string(quote: UInt32) -> Token {
        position += 1
        var text = String.UnicodeScalarView()
        while let c = peek() {
            position += 1
            switch c {
            case quote: return .string(String(text))
            case 0x0A: return .other
            case 0x5C:
                if peek() == nil { continue }
                if peek() == 0x0A { position += 1 } else { text.append(escape()) }
            default: text.append(Tokenizer.scalar(c))
            }
        }
        return .string(String(text))
    }

    private func startsIdentifier() -> Bool {
        guard let first = peek() else { return false }
        func isEscape(_ offset: Int) -> Bool { peek(offset) == 0x5C && peek(offset + 1) != 0x0A }
        if first == 0x2D {
            guard let second = peek(1) else { return false }
            return Tokenizer.isNameStart(second) || second == 0x2D || isEscape(1)
        }
        return Tokenizer.isNameStart(first) || isEscape(0)
    }

    private mutating func identifier() -> String {
        var text = String.UnicodeScalarView()
        while let c = peek() {
            if Tokenizer.isNameStart(c) || (0x30...0x39).contains(c) || c == 0x2D {
                position += 1
                text.append(Tokenizer.scalar(c))
            } else if c == 0x5C, peek(1) != 0x0A {
                position += 1
                text.append(escape())
            } else {
                break
            }
        }
        return String(text)
    }

    /// 反斜杠已经吃掉
    private mutating func escape() -> Unicode.Scalar {
        guard let first = peek() else { return "\u{FFFD}" }
        guard Tokenizer.hexValue(first) != nil else {
            position += 1
            return Tokenizer.scalar(first)
        }
        var value: UInt32 = 0, digits = 0
        while digits < 6, let c = peek(), let digit = Tokenizer.hexValue(c) {
            value = value << 4 | digit
            digits += 1
            position += 1
        }
        if let c = peek(), Tokenizer.isSpace(c) { position += 1 }
        return value == 0 ? "\u{FFFD}" : Tokenizer.scalar(value)
    }

    private static func isSpace(_ c: UInt32) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A }
    private static func isNameStart(_ c: UInt32) -> Bool { c >= 0x80 || c == 0x5F || (0x41...0x5A).contains(c) || (0x61...0x7A).contains(c) }
    private static func scalar(_ c: UInt32) -> Unicode.Scalar { Unicode.Scalar(c) ?? "\u{FFFD}" }
    private static func hexValue(_ c: UInt32) -> UInt32? {
        switch c {
        case 0x30...0x39: return c - 0x30
        case 0x41...0x46: return c - 0x37
        case 0x61...0x66: return c - 0x57
        default: return nil
        }
    }
}

extension String {
    /// CSS 关键字只对 ASCII 字母不分大小写
    var asciiLowercased: String { String(String.UnicodeScalarView(unicodeScalars.map { ("A"..."Z").contains($0) ? Unicode.Scalar($0.value + 32)! : $0 })) }
}
