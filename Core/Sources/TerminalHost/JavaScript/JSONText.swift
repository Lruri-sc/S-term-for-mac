import Foundation

/// `JSON.parse` 的结果
enum JSONValue {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    /// 对象的一个属性；不是对象或没有这个键时为 nil（= JS 的 undefined）
    subscript(key: String) -> JSONValue? {
        if case .object(let members) = self { return members[key] }
        return nil
    }

    var stringValue: String? {
        if case .string(let text) = self { return text }
        return nil
    }

    /// JS 里当条件用时算真还是假
    var isTruthy: Bool {
        switch self {
        case .null: return false
        case .bool(let value): return value
        case .number(let value): return !(value == 0 || value.isNaN)
        case .string(let text): return !text.isEmpty
        case .array, .object: return true
        }
    }
}

/// 哪一行写错了，错在哪里。这几句话直接给用户看
struct JSONSyntaxError: Error, Equatable {
    /// 从 1 数起
    let line: Int
    let reason: String
}

/// 和 `JSON.parse` 一样严格的解析器。不用 JSONSerialization：它会放过 BOM、尾随逗号这类写法，
/// 而原版遇到语法错误是整份配置退回默认值，宽严不一致用户看到的结果就不一样。
enum JSONText {
    static func parse(_ text: String) throws -> JSONValue {
        var parser = Parser(bytes: Array(text.utf8))
        return try parser.parseDocument()
    }

    /// `JSON.stringify` 对一个字符串的输出（只会用在本模块自己的默认值上，它们全是可打印 ASCII）
    static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private struct Parser {
        let bytes: [UInt8]
        var position = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        /// 还没收尾的容器。用显式的栈而不是递归，并且嵌得太深的部分只查语法、不保留：
        /// 配置文件里堆几十万个 "[" 不该把调用栈撑爆（释放这种值也是递归的）。
        private struct Container {
            var elements: [JSONValue] = []
            var members: [String: JSONValue] = [:]
            /// 正在读的这个值的键；数组没有
            var pendingKey: String?
        }

        private static let maximumKeptDepth = 64

        mutating func parseDocument() throws -> JSONValue {
            var stack: [Container] = []
            while true {
                skipWhitespace()
                var value: JSONValue
                switch try next() {
                case UInt8(ascii: "["):
                    skipWhitespace()
                    if peek() != UInt8(ascii: "]") {
                        stack.append(Container())
                        continue
                    }
                    position += 1
                    value = .array([])
                case UInt8(ascii: "{"):
                    skipWhitespace()
                    if peek() != UInt8(ascii: "}") {
                        stack.append(Container(pendingKey: try parseKey()))
                        continue
                    }
                    position += 1
                    value = .object([:])
                case Self.quote: value = .string(try parseString())
                case UInt8(ascii: "t"): value = try parseWord("rue", .bool(true))
                case UInt8(ascii: "f"): value = try parseWord("alse", .bool(false))
                case UInt8(ascii: "n"): value = try parseWord("ull", .null)
                default:
                    position -= 1
                    value = .number(try parseNumber())
                }

                // 一个值读完了：填进外层容器；容器跟着收尾的话，它自己又成了一个读完的值
                attach: while true {
                    let end = position
                    skipWhitespace()
                    guard let last = stack.indices.last else {
                        guard position == bytes.count else {
                            // 整份配置外面的那对括号忘了写的话，第一个名字自己就成了一个完整的值
                            let isClosed = [UInt8(ascii: "}"), UInt8(ascii: "]")].contains(bytes[end - 1])
                            throw isClosed ? error(commonMistake ?? "unexpected text after the end") : error("missing \"{\"", at: 0)
                        }
                        return value
                    }
                    if last > Parser.maximumKeptDepth { value = .null }
                    // 就地改，不要取出来改完再放回去：那样每加一个元素都会把整个容器复制一遍
                    if let key = stack[last].pendingKey {
                        stack[last].members[key] = value        // 重名的键：后面的赢
                        if try readSeparator(after: end, closer: "}") {
                            stack[last].pendingKey = try parseKey()
                            break attach
                        }
                        value = .object(stack.removeLast().members)
                    } else {
                        stack[last].elements.append(value)
                        if try readSeparator(after: end, closer: "]") { break attach }
                        value = .array(stack.removeLast().elements)
                    }
                }
            }
        }

        private static let quote = UInt8(ascii: "\"")

        private func peek() -> UInt8? { position < bytes.count ? bytes[position] : nil }

        private mutating func next() throws -> UInt8 {
            guard position < bytes.count else { throw error("the file ends too early") }
            position += 1
            return bytes[position - 1]
        }

        /// 一个值读完了（到 `end` 为止），后面是逗号还是收尾的括号。返回 true：是逗号，还有下一个
        private mutating func readSeparator(after end: Int, closer: Unicode.Scalar) throws -> Bool {
            if peek() == UInt8(ascii: ",") {
                let comma = position
                position += 1
                skipWhitespace()
                if peek() == UInt8(ascii: "}") || peek() == UInt8(ascii: "]") { throw error("extra \",\"", at: comma) }
                return true
            }
            if peek() == UInt8(ascii: closer) {
                position += 1
                return false
            }
            guard let found, found != "}", found != "]" else { throw error("missing \"\(closer)\"", at: end) }
            if let mistake = commonMistake { throw error(mistake) }
            if position == end, found.isLetter || found.isNumber {
                // 22px 忘了加引号；或者 ""Fira Code", serif" 里面的引号忘了加反斜杠
                throw error(bytes[end - 1] == Self.quote ? "quotes inside text must be written as \\\"" : "text needs double quotes")
            }
            // 说少逗号的那一行，不说发现不对的下一行
            throw error("missing \",\"", at: end)
        }

        private mutating func skipWhitespace() {
            while position < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[position]) { position += 1 }
        }

        private mutating func parseWord(_ rest: String, _ value: JSONValue) throws -> JSONValue {
            let start = position
            for byte in rest.utf8 where try next() != byte { throw error("text needs double quotes", at: start) }
            return value
        }

        private mutating func parseKey() throws -> String {
            guard peek() == Self.quote else { throw error(found == nil ? "missing \"}\"" : commonMistake ?? "names need double quotes") }
            position += 1
            let key = try parseString()
            skipWhitespace()
            guard peek() == UInt8(ascii: ":") else { throw error(commonMistake ?? "missing \":\"") }
            position += 1
            return key
        }

        private mutating func parseNumber() throws -> Double {
            let start = position
            func isDigit(_ byte: UInt8?) -> Bool { byte.map { $0 &- 0x30 < 10 } ?? false }
            if peek() == UInt8(ascii: "-") { position += 1 }
            func badNumber() -> JSONSyntaxError { error("bad number", at: start) }
            if peek() == UInt8(ascii: "0") {
                position += 1                                   // 0 后面不能再跟数字（010 是错的）
            } else {
                guard isDigit(peek()) else { throw position > start ? badNumber() : notAValue }
                while isDigit(peek()) { position += 1 }
            }
            if peek() == UInt8(ascii: ".") {
                position += 1
                guard isDigit(peek()) else { throw badNumber() }
                while isDigit(peek()) { position += 1 }
            }
            if peek() == UInt8(ascii: "e") || peek() == UInt8(ascii: "E") {
                position += 1
                if peek() == UInt8(ascii: "+") || peek() == UInt8(ascii: "-") { position += 1 }
                guard isDigit(peek()) else { throw badNumber() }
                while isDigit(peek()) { position += 1 }
            }
            return JSText.decimal(bytes[start..<position].map { Unicode.Scalar($0) })
        }

        /// 开头的引号已经读掉
        private mutating func parseString() throws -> String {
            // JSON 里的 \ud83d\ude00 要能拼成一个字符，所以先攒 UTF-16；落单的代理项解码时变成 U+FFFD
            var units: [UInt16] = []
            var plain = position
            func copyPlain(upTo end: Int) { units.append(contentsOf: String(decoding: bytes[plain..<end], as: UTF8.self).utf16) }
            while true {
                guard let byte = peek(), byte != 0x0A, byte != 0x0D else { throw error("missing closing quote", at: plain) }
                position += 1
                if byte == Self.quote {
                    copyPlain(upTo: position - 1)
                    return String(decoding: units, as: UTF16.self)
                }
                if byte < 0x20 { throw error("tab or control character inside quotes", at: position - 1) }
                guard byte == UInt8(ascii: "\\") else { continue }
                copyPlain(upTo: position - 1)
                switch try next() {
                case UInt8(ascii: "\""): units.append(0x22)
                case UInt8(ascii: "\\"): units.append(0x5C)
                case UInt8(ascii: "/"): units.append(0x2F)
                case UInt8(ascii: "b"): units.append(0x08)
                case UInt8(ascii: "f"): units.append(0x0C)
                case UInt8(ascii: "n"): units.append(0x0A)
                case UInt8(ascii: "r"): units.append(0x0D)
                case UInt8(ascii: "t"): units.append(0x09)
                case UInt8(ascii: "u"): units.append(try parseHex4())
                default:
                    position -= 1
                    throw error(found.map { $0.isNewline ? "missing closing quote" : "unknown escape \\\($0)" } ?? "missing closing quote")
                }
                plain = position
            }
        }

        private mutating func parseHex4() throws -> UInt16 {
            var value: UInt16 = 0
            let start = position
            for _ in 0..<4 {
                guard let digit = Character(Unicode.Scalar(try next())).hexDigitValue else { throw error("\\u needs four hex digits", at: start) }
                value = value << 4 | UInt16(digit)
            }
            return value
        }

        // MARK: 错在哪里

        private func error(_ reason: String, at offset: Int? = nil) -> JSONSyntaxError {
            // 读到头才发现不对的，算在最后一行有字的上面
            let end = bytes.lastIndex { ![0x20, 0x09, 0x0A, 0x0D].contains($0) } ?? 0
            let before = bytes[..<min(offset ?? position, end)]
            // \r\n 算一次换行
            let breaks = before.indices.filter { before[$0] == 0x0A || (before[$0] == 0x0D && bytes[$0 + 1] != 0x0A) }
            return JSONSyntaxError(line: breaks.count + 1, reason: reason)
        }

        /// 现在这个位置上的字
        private var found: Character? { String(decoding: bytes[position...].prefix(32), as: UTF8.self).first }

        /// 这里该是一个值
        private var notAValue: JSONSyntaxError {
            if let found, ",:}]".contains(found) { return error("missing value") }
            if let found, ".+".contains(found) { return error("bad number") }
            return error(commonMistake ?? "text needs double quotes")
        }

        /// 本来就不能出现在 JSON 里的：注释、中文标点、从网页上带过来的看不见的字符
        private var commonMistake: String? {
            guard let found, let scalar = found.unicodeScalars.first else { return nil }
            if found == "/" { return "comments are not allowed" }
            if let right = Self.punctuation[found] { return "replace \(found) with \(right)" }
            switch scalar.properties.generalCategory {
            case .control, .format, .spaceSeparator, .lineSeparator, .paragraphSeparator, .unassigned, .privateUse:
                return String(format: "unexpected character U+%04X", scalar.value)
            default: return nil
            }
        }

        private static let punctuation: [Character: Character] = [
            "，": ",", "：": ":", "“": "\"", "”": "\"", "‘": "\"", "’": "\"", "'": "\"", "＂": "\"", "【": "[", "】": "]", "｛": "{", "｝": "}"
        ]
    }
}
