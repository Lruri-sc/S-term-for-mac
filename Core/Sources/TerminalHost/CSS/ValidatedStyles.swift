import Basics
import Foundation

/// 能直接拿来画的样式（原版的 `validatedStyles` 和 `applyFontSize`）：
/// 逐项确认是合法的 CSS 值，不合法的那一项退回样式表的默认值，再求成数。
public struct ValidatedStyles {
    /// 字体列表的原文。随包的图标字体不在里面，由 TextStack 接到末尾
    public let fontFamily: String
    public let lineHeight: CSSLineHeight
    /// 百分比的基准：光标所在那一行的宽
    public private(set) var cursorWidth = CSSLength(pixels: 0)
    /// 百分比的基准：光标所在那一行的高
    public private(set) var cursorHeight = CSSLength(pixels: 0)
    /// 百分比的基准：光标块自己的高
    public private(set) var cursorTranslateY = CSSLength(pixels: 0)

    public let textColor: RGBA
    /// 窗口底色
    public let backgroundColor: RGBA
    /// 反显（SGR 7）和光标块上的字色、反显的底色。只有配置里用到 currentcolor 时才和上面两个不同
    public let inverseTextColor: RGBA
    public let inverseBackgroundColor: RGBA
    public let cursorColor: RGBA
    /// OSC 10 / 11 查询的应答（`rgb:rrrr/gggg/bbbb`）
    public let textColorSpec: String
    public let backgroundColorSpec: String

    /// 相对配置字号加减了几个像素
    public private(set) var fontZoom: Double

    /// 要求的字号，CSS px，已含缩放
    private(set) var specifiedFontSize = 0.0
    private let configuredFontSize: Double
    private let configuredCursor: (width: CursorLength, height: CursorLength, translateY: CursorLength)

    private struct CursorLength {
        let length: CSSLength
        /// 写成 `10px` 这样的才有
        let pixels: Double?
    }

    /// 重新读了配置时，传入原来的 `fontZoom` 就能保住缩放
    public init(_ settings: Settings, fontZoom: Double = 0) {
        let defaults = Settings()
        /// 写得不合法就用默认值
        func usable(_ item: KeyPath<Settings, String>) -> String {
            let text = settings[keyPath: item]
            return ValidatedStyles.accepts(text, as: item) ? text : defaults[keyPath: item]
        }

        fontFamily = usable(\.fontFamily)
        lineHeight = CSSLineHeight.parse(usable(\.lineHeight))!

        configuredFontSize = JSText.parseFloat(settings.fontSize)
        func cursorLength(_ item: KeyPath<Settings, String>) -> CursorLength {
            let text = usable(item)
            let isPlain = JSText.trim(text).range(of: "^-?[0-9]+(\\.[0-9]+)?px$", options: .regularExpression) != nil
            return CursorLength(length: CSSLength.parse(text, allowsNegative: ValidatedStyles.allowsNegative(item))!, pixels: isPlain ? JSText.parseFloat(text) : nil)
        }
        configuredCursor = (cursorLength(\.cursorWidth), cursorLength(\.cursorHeight), cursorLength(\.cursorTranslateY))

        let text = CSSColor.parse(usable(\.textColor))!, background = CSSColor.parse(usable(\.backgroundColor))!
        // currentcolor 指所在元素的字色：正文和底色外面是网页默认的黑字，反显的字外面是正文，反显的底跟着反显的字
        let textColor = text.resolved(current: .black), backgroundColor = background.resolved(current: .black)
        let inverseTextColor = background.resolved(current: textColor)
        self.textColor = textColor.rgba
        self.backgroundColor = backgroundColor.rgba
        self.inverseTextColor = inverseTextColor.rgba
        inverseBackgroundColor = text.resolved(current: inverseTextColor).rgba
        let cursor = settings.cursorColor.flatMap { ValidatedStyles.isColor($0) ? CSSColor.parse($0) : nil } ?? .absolute(AbsoluteColor(rgb: 0x444444))
        cursorColor = cursor.resolved(current: textColor).rgba
        textColorSpec = ValidatedStyles.spec(textColor) ?? "rgb:0000/0000/0000"
        backgroundColorSpec = ValidatedStyles.spec(backgroundColor) ?? "rgb:ffff/ffff/ffff"

        self.fontZoom = fontZoom
        applyFontSize()
    }

    // MARK: 字号

    /// 实际用的字号，CSS px。浏览器把字号限制在 10000 设备像素以内
    public func fontSize(devicePixelRatio: Double) -> Double { min(specifiedFontSize, 10_000 / devicePixelRatio) }

    /// 字号加减几个像素（Cmd + / Cmd −）；0 表示恢复成配置里的字号（Cmd 0）
    public mutating func changeFontSize(by delta: Double) {
        fontZoom = delta == 0 ? 0 : fontZoom + delta
        applyFontSize()
    }

    private static let minimumFontSize = 6.0

    private mutating func applyFontSize() {
        specifiedFontSize = max(ValidatedStyles.minimumFontSize, configuredFontSize + fontZoom)
        fontZoom = specifiedFontSize - configuredFontSize
        cursorWidth = scaled(configuredCursor.width)
        cursorHeight = scaled(configuredCursor.height)
        cursorTranslateY = scaled(configuredCursor.translateY)
    }

    /// 光标块的尺寸是照着配置的字号调的，跟着同比例缩放；`0.5em`、`calc(…)` 之类原样不动
    private func scaled(_ configured: CursorLength) -> CSSLength {
        guard fontZoom != 0, let pixels = configured.pixels else { return configured.length }
        return CSSLength(pixels: JSNumber.rounded(pixels * specifiedFontSize / configuredFontSize, 2))
    }

    // MARK: 校验

    /// 这一项写得合不合法
    static func accepts(_ text: String, as item: KeyPath<Settings, String>) -> Bool {
        if mentionsVariable(text) { return false }
        switch item {
        case \Settings.fontFamily: return CSSFontFamily.isValid(text)
        case \Settings.lineHeight: return CSSLineHeight.parse(text) != nil
        case \Settings.cursorWidth, \Settings.cursorHeight, \Settings.cursorTranslateY: return CSSLength.parse(text, allowsNegative: allowsNegative(item)) != nil
        default: return isColor(text)
        }
    }

    static func isColor(_ text: String) -> Bool { !mentionsVariable(text) && CSSColor.parse(text) != nil }

    private static func allowsNegative(_ item: KeyPath<Settings, String>) -> Bool { item == \Settings.cursorTranslateY }

    /// 原版直接在原文里找 `var(`（`/\bvar\s*\(/i`），写在引号或注释里也算
    private static func mentionsVariable(_ text: String) -> Bool {
        text.range(of: "(?<![A-Za-z0-9_])[Vv][Aa][Rr][\\s\\x{0B}\\x{FEFF}]*\\(", options: .regularExpression) != nil
    }

    private static func spec(_ color: AbsoluteColor) -> String? {
        color.serializedRGB.map { String(format: "rgb:%02x%02x/%02x%02x/%02x%02x", $0.x, $0.x, $0.y, $0.y, $0.z, $0.z) }
    }
}
