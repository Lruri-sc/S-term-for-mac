import Basics
import Foundation

/// 一份读好的配置（原版 `readSettings` 的返回值）。
/// CSS 项保留用户写的原文：它们是不是合法的 CSS 值由 `ValidatedStyles` 再判断一次。
public struct Settings: Equatable {
    public var fontFamily = "\"Faraco Hand\", \"Sue Ellen Francisco\", sans-serif"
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

    /// 配置文件不存在时写进去的内容，和原版的 `JSON.stringify(defaultSettings, null, 2)` 逐字节相同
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
    /// 逐项校验（原版 `sanitizeSettings`）：哪一项写错了就只把那一项退回默认值。
    /// `backgroundImage` 这里还是用户写的原文，转成绝对路径是 `SettingsStore` 的事。
    init(sanitizing user: JSONValue) {
        self.init()

        func text(_ key: String, _ path: WritableKeyPath<Settings, String>) {
            guard let value = user[key]?.stringValue, !JSText.trim(value).isEmpty else { return }
            self[keyPath: path] = value
        }
        text("fontFamily", \.fontFamily)
        text("cursorWidth", \.cursorWidth)
        text("cursorHeight", \.cursorHeight)
        text("cursorTranslateY", \.cursorTranslateY)
        text("textColor", \.textColor)
        text("backgroundColor", \.backgroundColor)

        let size = JSText.trim(user["fontSize"]?.stringValue ?? "")
        if Settings.isPixelSize(size), Settings.isPositive(JSText.parseFloat(size)) { fontSize = size }

        let height: String
        switch user["lineHeight"] {
        case .number(let value): height = JSText.string(from: value)
        case .string(let value): height = JSText.trim(value)
        default: height = ""
        }
        if Settings.isPositive(JSText.parseFloat(height)) { lineHeight = height }

        backgroundImage = user["backgroundImage"]?.stringValue

        if case .number(let lines) = user["scrollback"], lines.rounded() == lines, lines >= 0, lines.isFinite {
            scrollback = Int(min(lines, Settings.maximumScrollback))
        }

        if case .array(let entries) = user["palette"], entries.count == 16 {
            let colors = entries.compactMap { $0.stringValue.flatMap(HexColor.parse) }
            if colors.count == 16 { palette = colors }
        }

        if let color = user["cursorColor"]?.stringValue, color.utf16.count <= 64 {
            let trimmed = JSText.trim(color)
            if !trimmed.isEmpty { cursorColor = trimmed }
        }
    }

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
