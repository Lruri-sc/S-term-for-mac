import Basics
import Foundation

/// 一份读好的配置（原版 `readSettings` 的返回值）。
/// CSS 项保留用户写的原文：它们是不是合法的 CSS 值由 `ValidatedStyles` 再判断一次。
public struct Settings: Equatable {
    public var fontFamily = "\"Dudu Calligraphy\", \"Faraco Hand\", \"Sue Ellen Francisco\", sans-serif"
    public var fontSize = "22px"
    public var lineHeight = "1.3"
    public var cursorWidth = "10px"
    public var cursorHeight = "20px"
    public var cursorTranslateY = "-5px"
    public var textColor = "#000000"
    public var backgroundColor = "#ffffff"
    /// 背景图文件的绝对路径；nil = 不用背景图
    public var backgroundImage: String?
    /// 回滚行数
    public var scrollback = 1200
    /// ANSI 0–15；nil = 用内置的
    public var palette: [RGBA]?
    /// 光标块的颜色（CSS 原文）；nil = 用样式表里的
    public var cursorColor: String?

    /// 默认配置
    public init() {}

    /// xterm 把 scrollback 压在这个数以内
    static let maximumScrollback = 4_294_967_295.0

    /// 配置文件不存在时写进去的内容。写法和原版的 `JSON.stringify(defaultSettings, null, 2)` 一样，内容只有字体不同
    static let defaultFileContents: String = {
        let defaults = Settings()
        let members: [(String, String)] = [
            ("fontFamily", JSONText.quoted(defaults.fontFamily)),
            ("fontSize", JSONText.quoted(defaults.fontSize)),
            ("lineHeight", JSONText.quoted(defaults.lineHeight)),
            ("cursorWidth", JSONText.quoted(defaults.cursorWidth)),
            ("cursorHeight", JSONText.quoted(defaults.cursorHeight)),
            ("cursorTranslateY", JSONText.quoted(defaults.cursorTranslateY)),
            ("textColor", JSONText.quoted(defaults.textColor)),
            ("backgroundColor", JSONText.quoted(defaults.backgroundColor)),
            ("backgroundImage", JSONText.quoted("")),
            ("scrollback", String(defaults.scrollback)),
        ]
        return "{\n" + members.map { "  \"\($0.0)\": \($0.1)" }.joined(separator: ",\n") + "\n}"
    }()
}

extension Settings {
    /// 逐项校验（原版 `sanitizeSettings`）：哪一项写错了就只把那一项退回默认值，并往 `mistakes` 里记一句，直接给用户看。
    /// 写成 null 或者空着的当作没写，不算错。
    /// `backgroundImage` 这里还是用户写的原文，转成绝对路径是 `SettingsStore` 的事。
    init(sanitizing user: JSONValue, mistakes: inout [String]) {
        self.init()

        func written(_ key: String) -> JSONValue? {
            switch user[key] {
            case nil, .null: return nil
            case .string(let text) where JSText.trim(text).isEmpty: return nil
            case let value: return value
            }
        }
        func text(_ key: String, _ item: WritableKeyPath<Settings, String>, _ expected: String) {
            guard let value = written(key) else { return }
            if let text = value.stringValue { self[keyPath: item] = text }
            if value.stringValue.map({ !ValidatedStyles.accepts($0, as: item) }) ?? true { mistakes.append("\(key) must be \(expected)") }
        }
        text("fontFamily", \.fontFamily, "a font list like \"Menlo, monospace\"")

        if let value = written("fontSize") {
            let size = JSText.trim(value.stringValue ?? "")
            if Settings.isPixelSize(size), Settings.isPositive(JSText.parseFloat(size)) { fontSize = size } else { mistakes.append("fontSize must look like \"22px\"") }
        }

        if let value = written("lineHeight") {
            let height: String
            switch value {
            case .number(let value): height = JSText.string(from: value)
            case .string(let value): height = JSText.trim(value)
            default: height = ""
            }
            let isPositive = Settings.isPositive(JSText.parseFloat(height))
            if isPositive { lineHeight = height }
            if !isPositive || !ValidatedStyles.accepts(height, as: \.lineHeight) { mistakes.append("lineHeight must be a number like 1.3") }
        }

        text("cursorWidth", \.cursorWidth, "a length like \"10px\"")
        text("cursorHeight", \.cursorHeight, "a length like \"20px\"")
        text("cursorTranslateY", \.cursorTranslateY, "a length like \"-5px\"")

        if let value = written("cursorColor") {
            let text = value.stringValue ?? "", color = JSText.trim(text)
            let isShort = !color.isEmpty && text.utf16.count <= 64
            if isShort { cursorColor = color }
            if !isShort || !ValidatedStyles.isColor(color) { mistakes.append("cursorColor must be a color like \"#444444\"") }
        }

        // 旧配置里文字颜色叫 color
        let usesOldName = user["color"]?.isTruthy == true && user["textColor"]?.isTruthy != true
        text(usesOldName ? "color" : "textColor", \.textColor, "a color like \"#000000\"")
        text("backgroundColor", \.backgroundColor, "a color like \"#ffffff\"")

        if let value = written("backgroundImage") {
            backgroundImage = value.stringValue
            if backgroundImage == nil { mistakes.append("backgroundImage must be the path of a picture") }
        }

        if let value = written("scrollback") {
            if case .number(let lines) = value, lines.rounded() == lines, lines >= 0, lines.isFinite {
                scrollback = Int(min(lines, Settings.maximumScrollback))
            } else {
                mistakes.append("scrollback must be a whole number like 1200")
            }
        }

        if let value = written("palette") {
            if case .array(let entries) = value {
                let colors = entries.map { $0.stringValue.flatMap(HexColor.parse) }
                if entries.count != 16 {
                    mistakes.append("palette needs 16 colors, not \(entries.count)")
                } else if let wrong = colors.firstIndex(of: nil) {
                    mistakes.append("palette color \(wrong + 1) must look like \"#ff0000\"")
                } else {
                    palette = colors.compactMap { $0 }
                }
            } else {
                mistakes.append("palette must be a list of 16 colors like \"#ff0000\"")
            }
        }

        // 不是英文字母开头的，像 "//"、"_旧的"、"说明"，是用户写的注释
        if case .object(let members) = user {
            for key in members.keys.sorted() where key.first.map({ $0.isASCII && $0.isLetter }) == true && !Settings.names.contains(key) {
                mistakes.append("unknown setting \"\(key.prefix(40))\"")
            }
        }
    }

    private static let names: Set<String> = [
        "fontFamily", "fontSize", "lineHeight", "cursorWidth", "cursorHeight", "cursorTranslateY", "cursorColor",
        "textColor", "color", "backgroundColor", "backgroundImage", "scrollback", "palette"
    ]

    private static func isPositive(_ value: Double) -> Bool { value.isFinite && value > 0 }

    /// `/^\d*\.?\d+px$/`
    private static func isPixelSize(_ text: String) -> Bool {
        guard text.hasSuffix("px") else { return false }
        let parts = text.dropLast(2).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, let last = parts.last, !last.isEmpty else { return false }
        return parts.allSatisfy { $0.unicodeScalars.allSatisfy(JSText.isDigit) }
    }
}

/// `/^#[0-9a-fA-F]{6}$/`：调色板和窗口底色只认这一种写法
public enum HexColor {
    /// 写法不对时为 nil
    public static func parse(_ text: String) -> RGBA? {
        let bytes = Array(text.utf8)
        guard bytes.count == 7, bytes[0] == UInt8(ascii: "#") else { return nil }
        var value: UInt32 = 0
        for byte in bytes.dropFirst() {
            guard let digit = Character(Unicode.Scalar(byte)).hexDigitValue else { return nil }
            value = value << 4 | UInt32(digit)
        }
        return RGBA(rgb: value)
    }
}
