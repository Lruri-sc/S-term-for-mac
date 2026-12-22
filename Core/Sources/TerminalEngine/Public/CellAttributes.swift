/// 一格的样式（= IBufferCell 里和样式有关的部分）
public struct CellAttributes: Equatable {
    /// 前景色与标志的原始位，布局见 Attributes / FgFlags
    public var fg: UInt32
    /// 背景色与标志的原始位
    public var bg: UInt32
    /// 下划线样式与颜色的原始位
    public var ext: UInt32
    /// OSC 8 链接编号，0 表示没有
    public var urlId: Int

    init(fg: UInt32, bg: UInt32, extended: ExtendedAttrs) {
        self.fg = fg
        self.bg = bg
        ext = extended.ext
        urlId = extended.urlId
    }

    // MARK: 标志

    public var isBold: Bool { fg & FgFlags.BOLD != 0 }
    public var isItalic: Bool { bg & BgFlags.ITALIC != 0 }
    public var isDim: Bool { bg & BgFlags.DIM != 0 }
    /// 链接也算有下划线
    public var isUnderline: Bool { (hasExtendedAttrs && extUnderlineStyle != 0) || fg & FgFlags.UNDERLINE != 0 }
    public var isBlink: Bool { fg & FgFlags.BLINK != 0 }
    public var isInverse: Bool { fg & FgFlags.INVERSE != 0 }
    public var isInvisible: Bool { fg & FgFlags.INVISIBLE != 0 }
    public var isStrikethrough: Bool { fg & FgFlags.STRIKETHROUGH != 0 }
    public var isOverline: Bool { bg & BgFlags.OVERLINE != 0 }

    // MARK: 前景 / 背景色

    public var isFgRGB: Bool { CellAttributes.isRGB(fg) }
    public var isBgRGB: Bool { CellAttributes.isRGB(bg) }
    public var isFgPalette: Bool { CellAttributes.isPalette(fg) }
    public var isBgPalette: Bool { CellAttributes.isPalette(bg) }
    public var isFgDefault: Bool { CellAttributes.isDefault(fg) }
    public var isBgDefault: Bool { CellAttributes.isDefault(bg) }
    /// 调色板编号或 0xRRGGBB，默认色是 -1
    public var fgColor: Int { CellAttributes.value(of: fg) ?? -1 }
    public var bgColor: Int { CellAttributes.value(of: bg) ?? -1 }

    // MARK: 下划线

    /// 0 无 1 单线 2 双线 3 波浪 4 点线 5 虚线
    public var underlineStyle: Int {
        guard fg & FgFlags.UNDERLINE != 0 else { return 0 }
        return hasExtendedAttrs ? Int(extUnderlineStyle) : Int(UnderlineStyle.SINGLE)
    }

    /// 下划线颜色，没单独设就是前景色
    public var underlineColor: Int {
        (hasExtendedAttrs ? CellAttributes.value(of: ext) : nil) ?? fgColor
    }

    public var isUnderlineColorDefault: Bool { CellAttributes.isDefault(underlineColorSource) }
    public var isUnderlineColorRGB: Bool { CellAttributes.isRGB(underlineColorSource) }
    public var isUnderlineColorPalette: Bool { CellAttributes.isPalette(underlineColorSource) }

    // MARK: -

    private var hasExtendedAttrs: Bool { bg & BgFlags.HAS_EXTENDED != 0 }
    private var extUnderlineStyle: UInt32 { (ext & ExtFlags.UNDERLINE_STYLE) >> ExtFlags.UNDERLINE_STYLE_SHIFT }
    /// 有扩展属性就只看它，哪怕里面没设颜色；没有才看前景色
    private var underlineColorSource: UInt32 { hasExtendedAttrs ? ext : fg }

    private static func isDefault(_ color: UInt32) -> Bool {
        color & Attributes.CM_MASK == Attributes.CM_DEFAULT
    }

    private static func isRGB(_ color: UInt32) -> Bool {
        color & Attributes.CM_MASK == Attributes.CM_RGB
    }

    private static func isPalette(_ color: UInt32) -> Bool {
        let mode = color & Attributes.CM_MASK
        return mode == Attributes.CM_P16 || mode == Attributes.CM_P256
    }

    private static func value(of color: UInt32) -> Int? {
        if isDefault(color) { return nil }
        return Int(color & (isRGB(color) ? Attributes.RGB_MASK : Attributes.PCOLOR_MASK))
    }
}
