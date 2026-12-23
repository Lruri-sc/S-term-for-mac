import Basics
import CoreGraphics
import CoreText
import Foundation
import TerminalHost
import TextStack

/// 排版环境：字体、字号、缩放比、颜色和量测值。
/// 相当于原版 :root 上的 CSS 变量，加上 `refreshMeasureFont()` 量出来的几个全局量。
public final class RowTypesetter {
    /// .history-line 的上下外边距
    public static let rowMargin = 2.0

    public private(set) var metrics = GridMetrics(fontSize: 16, columnWidth: 12.1, rowHeight: 0, lineBoxHeight: 0)
    /// 一个 CSS px 等于几个设备像素
    public private(set) var devicePixelRatio: Double = 2
    /// var(--text-color) / var(--bg-color)
    public var textColor = RGBA.black
    public var pageColor = RGBA.white
    /// 选中的文字底下垫的颜色。用户在系统设置里换了强调色之后重新取一次
    public var selectionColors = SelectionColors.system()
    public let builder: RowContentBuilder
    /// 配置里写的相对单位（em、ch、lh……）按这个换算，光标的宽高、偏移用得着。每次 configure 之后更新
    public private(set) var lengthContext = CSSLengthContext(devicePixelRatio: 2, viewportWidth: 0, viewportHeight: 0, fontSize: 32)

    private let library: FontLibrary
    private let measurer: StackMeasurer
    private var stack: FontStack?
    private var fonts: [FontKey: StyledFont] = [:]
    let shapedTexts = ShapedTextCache()
    /// 字体或缩放比每换一次加一：按旧字体整形的结果都不能用了
    private(set) var generation = 0

    private struct FontKey: Hashable {
        let isBold: Bool
        let isItalic: Bool
        let size: Double
        let letterSpacing: Double
    }

    public init(fonts library: FontLibrary) {
        self.library = library
        measurer = StackMeasurer()
        builder = RowContentBuilder(palette: Palette(), metrics: metrics, measurer: measurer)
    }

    /// 换字体 / 字号 / 行高 / 缩放比并重新量测（refreshMeasureFont 的量测部分）。返回行距变没变 ——
    /// 变了的话所有行身上按旧行距算出来的东西都过期，要作废重排。
    /// viewport 是内容区尺寸（CSS px），给 vh 这类单位用
    @discardableResult
    public func configure(fontFamily: String, fontSize: Double, lineHeight: CSSLineHeight, viewport: CGSize, devicePixelRatio: Double) -> Bool {
        self.devicePixelRatio = devicePixelRatio
        // 写得不合法的 font-family 等于没写，退回网页的默认字体
        stack = library.stack(fontFamily) ?? library.stack("Times")
        measurer.use(stack, fontSize: fontSize)
        fonts.removeAll()
        shapedTexts.removeAll()
        generation += 1

        let previous = metrics.rowHeight
        metrics.fontSize = fontSize
        metrics.columnWidth = measuredColumnWidth()
        lengthContext = makeLengthContext(viewport)
        let natural = lineHeight.devicePixels(in: lengthContext)
        lengthContext.lineHeight = natural.double
        (metrics.rowHeight, metrics.lineBoxHeight) = measuredRowHeight(natural)
        builder.metrics = metrics
        return metrics.rowHeight != previous
    }

    func font(bold: Bool, italic: Bool, size: Double, letterSpacing: Double) -> InlineFont {
        let key = FontKey(isBold: bold, isItalic: italic, size: size, letterSpacing: letterSpacing)
        if let known = fonts[key] { return known }
        guard let stack else { preconditionFailure("还没 configure 就排版") }
        let font = StyledFont(stack.font(cssSize: size, scale: devicePixelRatio, bold: bold, italic: italic, letterSpacing: letterSpacing * devicePixelRatio), cache: shapedTexts)
        fonts[key] = font
        return font
    }

    // MARK: 量测

    /// 一格多宽：可见 ASCII 的平均宽度、数字的平均宽度、半个汉字，取最大的
    private func measuredColumnWidth() -> Double {
        func mean(_ range: ClosedRange<UInt16>) -> Double {
            range.reduce(0) { $0 + measurer.measure([$1], bold: false, italic: false) } / Double(range.count)
        }
        let width = max(mean(0x20...0x7e), mean(0x30...0x39), measurer.measure([0x4e2d], bold: false, italic: false) / 2)
        return width.isFinite && width > 0 ? width : metrics.columnWidth
    }

    /// 样式表算出来的自然行距对齐到偶数个设备像素：不对齐的话行与行的边界落在半个像素上，会出现细缝；
    /// 取偶数是因为 ▀▄▌▐ 要把格子对半切
    private func measuredRowHeight(_ natural: LayoutUnit) -> (row: Double, lineBox: Double) {
        let margins = 2 * RowTypesetter.rowMargin
        let height = css(InlineLayout.Extent(font: strut, lineHeight: natural).height) + margins
        guard height > 0 else { return (metrics.rowHeight, metrics.lineBoxHeight) }
        let snapped = (height * devicePixelRatio / 2 + 0.5).rounded(.down) * 2 / devicePixelRatio
        let row = snapped > 0 ? snapped : height
        return (row, row - margins)
    }

    private var strut: InlineFont { font(bold: false, italic: false, size: metrics.fontSize, letterSpacing: 0) }

    private func makeLengthContext(_ viewport: CGSize) -> CSSLengthContext {
        var context = CSSLengthContext(devicePixelRatio: devicePixelRatio, viewportWidth: viewport.width, viewportHeight: viewport.height, fontSize: strut.size)
        guard let font = stack?.font(cssSize: metrics.fontSize, scale: devicePixelRatio).primaryFace.ctFont else { return context }
        /// 主字体里没有这个字就留着估计值
        func advance(_ character: UniChar) -> Double? {
            var glyph = CGGlyph(), character = character
            guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1) else { return nil }
            return CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1)
        }
        context.xHeight = CTFontGetXHeight(font)
        context.capHeight = CTFontGetCapHeight(font)
        context.zeroAdvance = advance(0x30) ?? context.zeroAdvance
        context.ideographAdvance = advance(0x6c34) ?? context.ideographAdvance
        return context
    }

    /// 写进样式里的行高：保留几位小数是原版定的
    var flowLineHeight: Double { JSNumber.rounded(metrics.lineBoxHeight, 3) }
    var collapsedLineHeight: Double { JSNumber.rounded(metrics.rowHeight, 2) }

    // MARK: CSS px 和设备像素

    /// CSS 长度 → 排版单位
    func length(_ css: Double) -> LayoutUnit { LayoutUnit(Double(Float(css * devicePixelRatio))) }
    /// line-height 的取整和别的长度不一样
    func lineHeight(_ css: Double) -> LayoutUnit { .round(Double(Float(css * devicePixelRatio))) }
    func css(_ length: LayoutUnit) -> Double { length.double / devicePixelRatio }
    func css(_ rect: LayoutRect) -> CGRect { CGRect(x: css(rect.x), y: css(rect.y), width: css(rect.width), height: css(rect.height)) }
    /// clientWidth 那几个属性只给整数
    func wholeCSS(_ length: LayoutUnit) -> Int { LayoutUnit(css(length)).roundInt }

    func colors(isActive: Bool) -> RowColors { RowColors(text: textColor, page: pageColor, selection: isActive ? selectionColors.active : selectionColors.inactive) }
}

/// 量字宽一律按 CSS 字号，和画布的缩放比无关
private final class StackMeasurer: TextMeasuring {
    private struct Key: Hashable {
        let text: [UInt16]
        let isBold: Bool
        let isItalic: Bool
    }

    private var stack: FontStack?
    private var fontSize = 16.0
    /// 锚定行每一段都要量，一屏里大多是反复出现的词和空格
    private var known: [Key: Double] = [:]
    private static let longestKept = 32, mostKept = 4096

    func use(_ stack: FontStack?, fontSize: Double) {
        (self.stack, self.fontSize) = (stack, fontSize)
        known.removeAll()
    }

    func measure(_ text: [UInt16], bold: Bool, italic: Bool) -> Double {
        guard text.count <= StackMeasurer.longestKept else { return width(text, bold, italic) }
        let key = Key(text: text, isBold: bold, isItalic: italic)
        if let width = known[key] { return width }
        if known.count >= StackMeasurer.mostKept { known.removeAll(keepingCapacity: true) }
        let measured = width(text, bold, italic)
        known[key] = measured
        return measured
    }

    private func width(_ text: [UInt16], _ bold: Bool, _ italic: Bool) -> Double {
        stack?.measureText(text, cssSize: fontSize, bold: bold, italic: italic) ?? 0
    }
}
