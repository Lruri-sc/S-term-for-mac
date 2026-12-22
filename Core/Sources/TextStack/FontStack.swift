import Basics
import Foundation

/// 解析好的一条 font-family
public final class FontStack {
    private struct GroupKey: Hashable {
        let style: FontStyle
        let size: FontSize
    }

    private struct FontKey: Hashable {
        let group: ObjectIdentifier
        let letterSpacing: Float
    }

    private let library: FontLibrary
    private let families: [FontFamily]
    private var groups: [GroupKey: FontGroup] = [:]
    private var fonts: [FontKey: TextFont] = [:]
    private var measurers: [ObjectIdentifier: CanvasMeasurer] = [:]

    init(library: FontLibrary, families: [FontFamily]) {
        self.library = library
        self.families = families
    }

    /// 排版用的字体。`cssSize`：CSS 字号；`scale`：一个 CSS px 等于几个设备像素；`letterSpacing`：设备像素。
    /// 同样的参数总是返回同一个对象，可以用 === 判断两段文字能不能一起整形
    public func font(cssSize: Double, scale: Double, bold: Bool = false, italic: Bool = false, letterSpacing: Double = 0) -> TextFont {
        let group = self.group(FontStyle(isBold: bold, isItalic: italic), FontSize(css: cssSize, scale: scale))
        let key = FontKey(group: ObjectIdentifier(group), letterSpacing: Float(letterSpacing))
        if let known = fonts[key] { return known }
        let font = TextFont(group, letterSpacing: Float(letterSpacing), shaper: library.shaper)
        fonts[key] = font
        return font
    }

    /// 等价于 canvas 2D 的 `measureText(text).width`：按 CSS 字号量，不乘缩放比
    public func measureText(_ text: [UInt16], cssSize: Double, bold: Bool = false, italic: Bool = false) -> Double {
        let group = self.group(FontStyle(isBold: bold, isItalic: italic), FontSize(css: cssSize, scale: 1))
        if let known = measurers[ObjectIdentifier(group)] { return known.width(of: text) }
        let measurer = CanvasMeasurer(group, shaper: library.shaper)
        measurers[ObjectIdentifier(group)] = measurer
        return measurer.width(of: text)
    }

    public func measureText(_ text: String, cssSize: Double, bold: Bool = false, italic: Bool = false) -> Double {
        measureText(Array(text.utf16), cssSize: cssSize, bold: bold, italic: italic)
    }

    private func group(_ style: FontStyle, _ size: FontSize) -> FontGroup {
        let key = GroupKey(style: style, size: size)
        if let known = groups[key] { return known }
        let group = FontGroup(library: library, families: families, style: style, size: size)
        groups[key] = group
        return group
    }
}
