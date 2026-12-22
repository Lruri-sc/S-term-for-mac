/// 扩展属性：下划线样式 / 颜色、超链接编号（ExtendedAttrs）。
///
/// 原版是对象、靠"改之前先 clone"保证格子之间互不影响；这里用值类型，天然如此。
struct ExtendedAttrs: Equatable {
    private var rawExt: UInt32
    private var rawUrlId: Int32

    init(ext: UInt32 = 0, urlId: Int = 0) {
        rawExt = ext
        rawUrlId = Int32(truncatingIfNeeded: urlId)
    }

    /// 下划线样式与颜色的原始位；有链接时样式固定显示为虚线
    var ext: UInt32 {
        guard rawUrlId != 0 else { return rawExt }
        return (rawExt & ~ExtFlags.UNDERLINE_STYLE) | (underlineStyle << ExtFlags.UNDERLINE_STYLE_SHIFT)
    }

    /// 下划线样式（UnderlineStyle）
    var underlineStyle: UInt32 {
        get {
            // 链接的样式盖过 SGR 设的样式
            if rawUrlId != 0 { return UnderlineStyle.DASHED }
            return (rawExt & ExtFlags.UNDERLINE_STYLE) >> ExtFlags.UNDERLINE_STYLE_SHIFT
        }
        set {
            rawExt &= ~ExtFlags.UNDERLINE_STYLE
            rawExt |= (newValue << ExtFlags.UNDERLINE_STYLE_SHIFT) & ExtFlags.UNDERLINE_STYLE
        }
    }

    /// 下划线颜色，编码同 fg / bg 的低 26 位
    var underlineColor: UInt32 {
        get { rawExt & (Attributes.CM_MASK | Attributes.RGB_MASK) }
        set {
            rawExt &= ~(Attributes.CM_MASK | Attributes.RGB_MASK)
            rawExt |= newValue & (Attributes.CM_MASK | Attributes.RGB_MASK)
        }
    }

    /// OSC 8 链接编号，0 表示没有
    var urlId: Int {
        get { Int(rawUrlId) }
        set { rawUrlId = Int32(truncatingIfNeeded: newValue) }
    }

    /// 有没有需要存进行里的信息。只看样式和链接，不看颜色 —— 原版如此
    var isEmpty: Bool {
        underlineStyle == UnderlineStyle.NONE && rawUrlId == 0
    }
}

/// 一格的样式（AttributeData）：前景 / 背景的颜色与标志位，加上扩展属性。
/// 读取侧的 isBold、getFgColor 等在 `CellAttributes` 里。
struct AttributeData: Equatable {
    var fg: UInt32 = 0
    var bg: UInt32 = 0
    var extended = ExtendedAttrs()

    static func fromColorRGB(_ r: Int, _ g: Int, _ b: Int) -> UInt32 {
        (UInt32(truncatingIfNeeded: r) & 255) << Attributes.RED_SHIFT
            | (UInt32(truncatingIfNeeded: g) & 255) << Attributes.GREEN_SHIFT
            | UInt32(truncatingIfNeeded: b) & 255
    }

    /// 让 bg 里的 HAS_EXTENDED 跟上 extended 的实际内容
    mutating func updateExtended() {
        if extended.isEmpty {
            bg &= ~BgFlags.HAS_EXTENDED
        } else {
            bg |= BgFlags.HAS_EXTENDED
        }
    }
}

/// 默认样式：默认前景 / 背景，无标志
let DEFAULT_ATTR_DATA = AttributeData()
