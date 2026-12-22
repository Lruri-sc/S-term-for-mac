/// 一行里的文字用什么字体。备用屏的行可能整行收过字距、或者缩过字号，行里没有自己单独指定的地方都跟着变
struct RowFonts {
    let typesetter: RowTypesetter
    /// CSS px
    var letterSpacing = 0.0
    var fontSize: Double

    init(_ typesetter: RowTypesetter) {
        self.typesetter = typesetter
        fontSize = typesetter.metrics.fontSize
    }

    /// 行自己的字体
    var strut: InlineFont { typesetter.font(bold: false, italic: false, size: fontSize, letterSpacing: letterSpacing) }

    func font(_ style: CellStyle, size: Double? = nil, letterSpacing spacing: Double? = nil) -> InlineFont {
        typesetter.font(bold: style.isBold, italic: style.isItalic, size: size ?? fontSize, letterSpacing: spacing ?? letterSpacing)
    }
}
