import Basics
import CoreGraphics

/// 排版用的字体：字体列表、字号、粗斜、字距都定下来之后的样子。长度都是设备像素
public final class TextFont {
    private let group: FontGroup
    private let shaper: TextShaper
    public let letterSpacing: Float

    init(_ group: FontGroup, letterSpacing: Float, shaper: TextShaper) {
        self.group = group
        self.letterSpacing = letterSpacing
        self.shaper = shaper
    }

    public var size: Double { Double(group.size.effective) }
    /// 列表里第一款找得到的字体。行高、装饰线只看它，回退字体不算
    public var primaryFace: FontFace { group.primary.face }
    public var metrics: FontMetrics { group.primary.metrics }
    /// 主字体的空格宽度，不含字距
    public var spaceWidth: Float { group.primary.spaceWidth }

    // MARK: 整形

    /// 把 `text` 的 [start, end) 整形；范围以外的文字只当上下文（阿拉伯字母的写法要看左右接着什么）。
    /// 一段文字里方向要相同，双向文字由调用方先切好。
    /// `isLineStart` / `trimsLineEnd`：这段在行首 / 行尾，标点挤压的规则不一样
    public func shape(_ text: [UInt16], _ start: Int, _ end: Int, isRightToLeft: Bool = false, isLineStart: Bool = false, trimsLineEnd: Bool = false) -> ShapeResult {
        let edges = PunctuationTrimmer.Edges(isLineStart: isLineStart, trimsEnd: trimsLineEnd)
        let options = TextShaper.Options(isRightToLeft: isRightToLeft, letterSpacing: letterSpacing, edges: edges)
        return shaper.shape(text, start..<end, with: group, options: options)
    }

    public func shape(_ text: String) -> ShapeResult {
        let units = Array(text.utf16)
        return shape(units, 0, units.count)
    }

    /// 断在软连字符上时，行尾补的那个连字符
    public private(set) lazy var hyphen: ShapeResult = shape(group.primary.shaping.glyph(0x2010) != 0 ? "\u{2010}" : "-")

    // MARK: 制表符

    /// 连续 `count` 个制表符。`position`：第一个从行首起的什么位置开始
    public func shapeTabs(_ count: Int, at position: Float, start: Int = 0, isRightToLeft: Bool = false) -> ShapeResult {
        let font = group.tabFont
        var run = ShapedRun(face: font.face, start: start, end: start + count)
        run.glyphs = Array(repeating: CGGlyph(truncatingIfNeeded: font.spaceGlyph), count: count)
        run.characters = (0..<count).map { Int32(start + (isRightToLeft ? count - 1 - $0 : $0)) }
        run.safeToBreak = Array(repeating: true, count: count)
        let interval = tabInterval(font)
        run.advances = (0..<count).map { saturated((($0 == 0 ? tabAdvance(font, at: position) : interval) * 65536).rounded()) }
        run.width = Float(run.advances.reduce(0) { $0 + Int64($1) }) / 65536
        var result = ShapeResult(start: start, end: start + count, isRightToLeft: isRightToLeft)
        result.insert(run)
        return result
    }

    /// 制表位间隔：8 个空格（tab-size 的初始值）
    private func tabInterval(_ font: SizedFont) -> Float {
        let interval = 8 * (font.spaceWidth + letterSpacing)
        return interval == 0 ? letterSpacing : interval
    }

    private func tabAdvance(_ font: SizedFont, at position: Float) -> Float {
        let interval = 8 * (font.spaceWidth + letterSpacing)
        guard interval != 0 else { return letterSpacing }
        var past = position.truncatingRemainder(dividingBy: interval)
        if past < 0 { past += interval }
        let distance = interval - past
        // 离下一个制表位不到半个空格就再跳一个，不然看不出有制表符
        return distance < font.spaceWidth / 2 ? distance + interval : distance
    }
}
