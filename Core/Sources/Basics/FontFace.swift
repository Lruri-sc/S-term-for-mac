import CoreText
import Foundation

/// 一个能直接拿来画的字体面：具体字体 + 字号 + 需不需要合成粗体 / 斜体。
/// 排版用的字号是设备像素（CSS 字号 × DPR）；`measureText` 用的是 CSS 字号。
public final class FontFace: Hashable {
    /// 字号 = pixelSize，不带任何变换矩阵（合成斜体由光栅化时的 textMatrix 负责）
    public let ctFont: CTFont
    public let pixelSize: Double
    /// 字体没有粗体面、要靠描边加粗
    public let syntheticBold: Bool
    /// 字体没有斜体面、要靠切变（0.25）
    public let syntheticItalic: Bool
    /// 彩色字形字体（Apple Color Emoji 这类），不走灰度掩膜
    public let hasColorGlyphs: Bool
    /// 进程内唯一，给字形缓存当键
    public let id: UInt32

    private static let lock = NSLock()
    private static var nextID: UInt32 = 1

    public init(ctFont: CTFont, pixelSize: Double, syntheticBold: Bool, syntheticItalic: Bool, hasColorGlyphs: Bool) {
        self.ctFont = ctFont
        self.pixelSize = pixelSize
        self.syntheticBold = syntheticBold
        self.syntheticItalic = syntheticItalic
        self.hasColorGlyphs = hasColorGlyphs
        FontFace.lock.lock()
        id = FontFace.nextID
        FontFace.nextID += 1
        FontFace.lock.unlock()
    }

    public static func == (a: FontFace, b: FontFace) -> Bool { a === b }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
