import CoreText
import Foundation

/// 字体度量，单位和字号一致（设备像素），取整规则同 Blink 的 SimpleFontData / FontMetrics
public struct FontMetrics: Equatable {
    /// 基线以上、以下各占多少，已经取整
    public let ascent: Int
    public let descent: Int
    public let lineGap: Float
    /// line-height: normal 时的行高
    public var lineSpacing: Int { ascent + descent + Int(lineGap.rounded(.toNearestOrAwayFromZero)) }

    /// 字体自己写的下划线：上边离基线多远（向下为正）、多粗。CSS 里写 from-font 才用得到；
    /// 默认的下划线、删除线画在哪只看字号和 `ascent`（规则在 Raster 的 TextDecoration 里）
    public let underlinePosition: Float
    public let underlineThickness: Float

    init(_ font: CTFont, familyName: String) {
        // 残缺的字体文件会给出 NaN 或者大得离谱的值
        func sane(_ value: CGFloat) -> Float { value.isFinite ? Float(min(max(value, -1e6), 1e6)) : 0 }
        var ascent = (sane(CTFontGetAscent(font)) + 0.5).rounded(.down)
        let descent = (sane(CTFontGetDescent(font)) + 0.5).rounded(.down)
        // 这三款的行距在苹果平台上历来要多出 15%
        if ["Times", "Helvetica", "Courier"].contains(familyName) { ascent += ((ascent + descent) * 0.15 + 0.5).rounded(.down) }
        self.ascent = Int(ascent)
        self.descent = Int(descent)
        lineGap = sane(CTFontGetLeading(font))
        underlineThickness = sane(CTFontGetUnderlineThickness(font))
        underlinePosition = -sane(CTFontGetUnderlinePosition(font))
    }
}
