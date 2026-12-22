import Basics
import TerminalEngine

/// 一格的前景 / 背景色，已经按调色板解析成具体颜色。
/// `text` / `page` 是配置里的文字色 / 背景色：反显（SGR 7）会把默认色对调出来，要到绘制时才知道具体值。
public enum CellColor: Hashable {
    case unset
    case text
    case page
    case rgb(UInt32)
}

/// 一段文字的全部样式。相邻两格样式相等才会并成一段，所以颜色按解析后的值比较：
/// 调色板 1 号红和 24 位的 #ff0000 是同一种样式。
public struct CellStyle: Hashable {
    /// SGR 4:n 的线型；单线是默认
    public enum LineStyle: UInt8 { case solid, double, wavy, dotted, dashed }

    public var foreground: CellColor = .unset
    public var background: CellColor = .unset
    public var isBold = false
    public var isItalic = false
    public var isDim = false
    public var isInvisible = false
    public var hasUnderline = false
    public var hasOverline = false
    public var hasStrikethrough = false
    /// 线型和颜色对这一段的所有装饰线生效（CSS 的 text-decoration-style / -color 就是这样），
    /// 但只有带下划线时才会设置
    public var lineStyle = LineStyle.solid
    public var lineColor: CellColor = .unset

    public init() {}

    public static let plain = CellStyle()
    public var hasDecoration: Bool { hasUnderline || hasOverline || hasStrikethrough }
}

/// 16 色调色板 + 256 色的推导
public struct Palette: Equatable {
    /// 内建 16 色，和原版（更早是 ansi-to-html 的配置）一致
    public static let builtin: [UInt32] = [
        0x000000, 0xff0000, 0x00ff00, 0xffff00, 0x0000ff, 0xff00ff, 0x00ffff, 0xffffff,
        0x808080, 0xff0000, 0x00ff00, 0xffff00, 0x0000ff, 0xff00ff, 0x00ffff, 0xffffff
    ]
    private var table: [UInt32]

    /// colors 必须正好 16 个，否则用内建的
    public init(_ colors: [UInt32]? = nil) {
        let base = colors.flatMap { $0.count == 16 ? $0 : nil } ?? Palette.builtin
        table = base
        table.reserveCapacity(256)
        let steps: [UInt32] = [0, 95, 135, 175, 215, 255]
        for i in 0..<216 { table.append(steps[i / 36] << 16 | steps[(i / 6) % 6] << 8 | steps[i % 6]) }
        for i in 0..<24 { let v = UInt32(8 + i * 10); table.append(v << 16 | v << 8 | v) }
    }

    /// 0...255 号颜色
    public subscript(index: Int) -> UInt32 { table[index & 0xff] }

    /// 一格的前景 / 背景。反显在这里就算进去：默认色对调后落到配置的文字色 / 背景色上，
    /// less 的状态栏、top 的表头、vim 的状态行全靠它。
    public func colors(of a: CellAttributes) -> (foreground: CellColor, background: CellColor) {
        var fg: CellColor = a.isFgDefault ? .unset : .rgb(a.isFgRGB ? UInt32(truncatingIfNeeded: a.fgColor) & 0xffffff : self[a.fgColor])
        var bg: CellColor = a.isBgDefault ? .unset : .rgb(a.isBgRGB ? UInt32(truncatingIfNeeded: a.bgColor) & 0xffffff : self[a.bgColor])
        if a.isInverse { (fg, bg) = (bg == .unset ? .page : bg, fg == .unset ? .text : fg) }
        return (fg, bg)
    }

    public func style(of a: CellAttributes) -> CellStyle {
        var s = CellStyle()
        (s.foreground, s.background) = colors(of: a)
        s.isBold = a.isBold
        s.isItalic = a.isItalic
        s.isDim = a.isDim
        s.isInvisible = a.isInvisible
        s.hasOverline = a.isOverline
        s.hasStrikethrough = a.isStrikethrough
        if a.isUnderline {
            s.hasUnderline = true
            switch a.underlineStyle {
            case 2: s.lineStyle = .double
            case 3: s.lineStyle = .wavy
            case 4: s.lineStyle = .dotted
            case 5: s.lineStyle = .dashed
            default: break
            }
            if !a.isUnderlineColorDefault {
                s.lineColor = .rgb(a.isUnderlineColorRGB ? UInt32(truncatingIfNeeded: a.underlineColor) & 0xffffff : self[a.underlineColor])
            }
        }
        return s
    }
}
