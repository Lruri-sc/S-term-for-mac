import Basics
import CoreGraphics
import Raster
import RowLayout
import TerminalHost

/// 字体、字号、缩放比、窗口尺寸 → 网格
extension TerminalSurface {
    /// 上次量测时的条件
    struct Measurement: Equatable {
        let fontSize: Double
        let scale: Double
        /// 样式表算出来的行高。写成 vh 的话窗口一变它就变
        let lineHeight: LayoutUnit
    }

    /// 配置里的长度按它换算
    var lengthContext: CSSLengthContext {
        var context = typesetter.lengthContext
        (context.viewportWidth, context.viewportHeight) = (container.viewport.width, container.viewport.height)
        return context
    }

    func adoptViewport() {
        guard let viewport = nextViewport else { return }
        nextViewport = nil
        let old = container.viewport
        guard viewport != old else { return }
        container.layoutIfNeeded()
        let top = container.cssScrollTop
        container.resize(to: viewport)
        find.invalidateLayout()
        if viewport.scale != old.scale {
            measureWindow()                        // 所有行的高度都要按新的缩放比重问，不能等到排队的时候
            if !isPinned { container.scroll(toCSS: top) }
        }
        if viewport.width != old.width || viewport.height != old.height { schedule(.resize) }
    }

    /// 重新量字。行距变了的话，每一行身上按旧行距算出来的东西全部作废
    func measureFont() {
        let viewport = container.viewport, fontSize = styles.fontSize(devicePixelRatio: viewport.scale)
        func current() -> Measurement {
            Measurement(fontSize: fontSize, scale: viewport.scale, lineHeight: styles.lineHeight.devicePixels(in: lengthContext))
        }
        guard measured != current() else { return }
        let hasNewPitch = typesetter.configure(fontFamily: styles.fontFamily, fontSize: fontSize, lineHeight: styles.lineHeight,
                                               viewport: CGSize(width: viewport.width, height: viewport.height), devicePixelRatio: viewport.scale)
        measured = current()
        rowOverhang = overhangOfText(scale: viewport.scale)
        styleGeneration += 1
        find.invalidateLayout()
        rows.invalidateGeometry()
        requestRender()                            // 光标是按旧的字宽、缩放比摆的
        guard hasNewPitch else { return }
        rows.rowPitchChanged()
        scrollToBottom()                           // 内容总高度变了，视口要重新贴到底部
    }

    /// 系统里装了、卸了字体：按配置重新挑一遍，全部重排
    public func reloadFonts() {
        fonts.systemFontsChanged()
        GlyphCache.shared.removeAll()              // 旧字体的字形不会再用到
        measured = nil
        measureWindow()
        rows.invalidateAll()
        requestRender()
    }

    /// 选中的底色、空格上的装饰线最多伸到行外多少设备像素。行距压得比字还矮时才明显；
    /// `RowBox.inkOverflow` 只管看得见的字，不含它们。至少算 1：▏ 这种比一个像素还细的竖条，平滑的边会多出一排
    private func overhangOfText(scale: Double) -> Int {
        guard let font = fonts.stack(styles.fontFamily)?.font(cssSize: typesetter.metrics.fontSize, scale: scale) else { return 1 }
        let textHeight = Double(font.metrics.ascent + font.metrics.descent), lineThickness = typesetter.metrics.fontSize * scale / 10
        return max(1, Int(((textHeight - typesetter.metrics.lineBoxHeight * scale) / 2 + lineThickness + 1).rounded(.up)))
    }

    /// 正好放下这么多列、这么多行，内容区要多大。和 `measureWindow` 反过来算
    public func size(columns: Int, rows: Int) -> CGSize {
        let metrics = typesetter.metrics
        return CGSize(width: (Double(columns) * metrics.columnWidth).rounded(.up) + 2 * Viewport.horizontalPadding,
                      height: (Double(rows) * metrics.rowHeight).rounded(.up) + 2 * Viewport.verticalPadding)
    }

    /// 按窗口的实际大小定网格（原版 getWindowSize）。引擎和 PTY 必须用同一组行列数，不然 shell 认为的换行点和网格对不上
    func measureWindow() {
        container.layoutIfNeeded()                 // 视口先按旧的内容站稳，再换网格
        measureFont()
        let width = container.cssClientWidth
        func count(_ length: Int, _ unit: Double, atLeast minimum: Int) -> Int { min(999, max(minimum, Int((Double(length) / unit).rounded(.down)))) }
        let cols = count(width, typesetter.metrics.columnWidth, atLeast: 2)         // 宽字符至少需要两列
        let lines = count(container.cssClientHeight, typesetter.metrics.rowHeight, atLeast: 1)

        if cols != terminal.cols || lines != terminal.rows {
            terminal.resize(cols: cols, rows: lines)
            rows.invalidateAll()                                                   // 软换行点可能变了，冻结的行也要重画
            requestRender()
        } else if width != measuredWidth {
            // 列数没变，像素宽度也会影响备用屏的行适配、普通屏的视觉折行和光标位置
            if rows.isAlternate { rows.dropCaches() }
            requestRender()
        }
        measuredWidth = width
        host?.surface(self, resizePTYTo: cols, rows: lines)
        if isPinned { scrollToBottom() }                                           // 窗口变矮不会自己滚：原来贴着底的，重排后接着贴
    }
}
