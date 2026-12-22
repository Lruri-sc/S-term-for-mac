import AppKit
import Basics
import Raster

/// 选中的文字底下垫的颜色
public struct SelectionColors: Equatable {
    /// 窗口有焦点 / 没焦点
    public var active: RGBA
    public var inactive: RGBA

    public init(active: RGBA, inactive: RGBA) { (self.active, self.inactive) = (active, inactive) }

    /// 系统设置里的选中色。网页不跟深色模式，所以总按浅色外观取
    public static func system() -> SelectionColors {
        var colors = SelectionColors(active: .clear, inactive: .clear)
        (NSAppearance(named: .aqua) ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            colors = SelectionColors(active: blendedWithWhite(.selectedTextBackgroundColor), inactive: blendedWithWhite(.unemphasizedSelectedTextBackgroundColor))
        }
        return colors
    }

    /// 换成盖在白底上看着一样的半透明色，底下的底色和图形才透得出来（Blink 的 Color::BlendWithWhite）
    private static func blendedWithWhite(_ color: NSColor) -> RGBA {
        guard let color = color.usingColorSpace(.sRGB) else { return .clear }
        let opaque = [color.redComponent, color.greenComponent, color.blueComponent].map { Int((Double($0) * 255).rounded()) }
        var blended: [Int] = []
        var alpha = 153
        for candidate in stride(from: 153, through: 204, by: 17) {
            alpha = candidate
            blended = opaque.map { Int(Float($0 - (255 - candidate)) / (Float(candidate) / 255)) }
            if blended.allSatisfy({ $0 >= 0 }) { break }
        }
        let bytes = blended.map { UInt8(max(0, min(255, $0))) }
        return RGBA(bytes[0], bytes[1], bytes[2], Double(alpha) / 255)
    }
}

/// 画一行要用到的颜色
struct RowColors {
    let text: RGBA
    let page: RGBA
    let selection: RGBA

    /// unset 返回 nil
    func resolve(_ color: CellColor) -> RGBA? {
        switch color {
        case .unset: return nil
        case .text: return text
        case .page: return page
        case .rgb(let value): return RGBA(rgb: value)
        }
    }

    /// 字的颜色。SGR 8 把字变透明，但单独指定了颜色的装饰线还看得见
    func foreground(of style: CellStyle) -> RGBA { style.isInvisible ? .clear : resolve(style.foreground) ?? text }

    func decoration(of style: CellStyle, font: InlineFont) -> TextDecoration? {
        guard style.hasDecoration else { return nil }
        var lines: TextDecoration.Lines = []
        if style.hasUnderline { lines.insert(.underline) }
        if style.hasOverline { lines.insert(.overline) }
        if style.hasStrikethrough { lines.insert(.lineThrough) }
        let line: TextDecoration.Style
        switch style.lineStyle {
        case .solid: line = .solid
        case .double: line = .double
        case .wavy: line = .wavy
        case .dotted: line = .dotted
        case .dashed: line = .dashed
        }
        return TextDecoration(lines: lines, style: line, color: resolve(style.lineColor) ?? foreground(of: style), fontSize: font.size, ascent: font.ascent)
    }
}
