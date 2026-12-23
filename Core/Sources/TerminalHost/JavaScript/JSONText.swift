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

struct JSONSyntaxError: Error {}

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
                case UInt8(ascii: "\""): value = .string(try parseString())
                case UInt8(ascii: "t"): value = try parseWord("rue", .bool(true))
                case UInt8(ascii: "f"): value = try parseWord("alse", .bool(false))
                case UInt8(ascii: "n"): value = try parseWord("ull", .null)
                default:
                    position -= 1
                    value = .number(try parseNumber())
                }

                // 一个值读完了：填进外层容器；容器跟着收尾的话，它自己又成了一个读完的值
                attach: while true {
                    skipWhitespace()
                    guard let last = stack.indices.last else {
                        guard position == bytes.count else { throw JSONSyntaxError() }
                        return value
                    }
                    if last > Parser.maximumKeptDepth { value = .null }
                    // 就地改，不要取出来改完再放回去：那样每加一个元素都会把整个容器复制一遍
                    if let key = stack[last].pendingKey {
                        stack[last].members[key] = value        // 重名的键：后面的赢
                        switch try next() {
                        case UInt8(ascii: ","):
                            skipWhitespace()
                            stack[last].pendingKey = try parseKey()
                            break attach
                        case UInt8(ascii: "}"): value = .object(stack.removeLast().members)
                        default: throw JSONSyntaxError()
                        }
                    } else {
                        stack[last].elements.append(value)
                        switch try next() {
                        case UInt8(ascii: ","): break attach
                        case UInt8(ascii: "]"): value = .array(stack.removeLast().elements)
                        default: throw JSONSyntaxError()
                        }
                    }
                }
            }
        }

        private func peek() -> UInt8? { position < bytes.count ? bytes[position] : nil }

        private mutating func next() throws -> UInt8 {
            guard position < bytes.count else { throw JSONSyntaxError() }
            position += 1
            return bytes[position - 1]
        }

        private mutating func skipWhitespace() {
            while position < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[position]) { position += 1 }
        }

        private mutating func parseWord(_ rest: String, _ value: JSONValue) throws -> JSONValue {
            for byte in rest.utf8 where try next() != byte { throw JSONSyntaxError() }
            return value
        }

        private mutating func parseKey() throws -> String {
            guard try next() == UInt8(ascii: "\"") else { throw JSONSyntaxError() }
            let key = try parseString()
            skipWhitespace()
            guard try next() == UInt8(ascii: ":") else { throw JSONSyntaxError() }
            return key
        }

        private mutating func parseNumber() throws -> Double {
            let start = position
            func isDigit(_ byte: UInt8?) -> Bool { byte.map { $0 &- 0x30 < 10 } ?? false }
            if peek() == UInt8(ascii: "-") { position += 1 }
            if peek() == UInt8(ascii: "0") {
                position += 1                                   // 0 后面不能再跟数字（010 是错的）
            } else {
                guard isDigit(peek()) else { throw JSONSyntaxError() }
                while isDigit(peek()) { position += 1 }
            }
            if peek() == UInt8(ascii: ".") {
                position += 1
                guard isDigit(peek()) else { throw JSONSyntaxError() }
                while isDigit(peek()) { position += 1 }
            }
            if peek() == UInt8(ascii: "e") || peek() == UInt8(ascii: "E") {
                position += 1
                if peek() == UInt8(ascii: "+") || peek() == UInt8(ascii: "-") { position += 1 }
                guard isDigit(peek()) else { throw JSONSyntaxError() }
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
                let byte = try next()
                if byte == UInt8(ascii: "\"") {
                    copyPlain(upTo: position - 1)
                    return String(decoding: units, as: UTF16.self)
                }
                if byte < 0x20 { throw JSONSyntaxError() }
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
                default: throw JSONSyntaxError()
                }
                plain = position
            }
        }

        private mutating func parseHex4() throws -> UInt16 {
            var value: UInt16 = 0
            for _ in 0..<4 {
                guard let digit = Character(Unicode.Scalar(try next())).hexDigitValue else { throw JSONSyntaxError() }
                value = value << 4 | UInt16(digit)
            }
            return value
        }
    }
}
