import Basics
import Raster

/// 画到画布上
extension RowBox {
    /// 把这一行画到画布上。(x, y) 是行 border box 左上角在画布里的设备像素坐标；画布的裁剪由调用方先设好。
    /// drawsCursor = false 时跳过光标（闪灭的那半秒）。预编辑文字不在这里画（它盖在所有行上面）
    public func paint(on canvas: Canvas, x: Int, y: Int, overlay: RowOverlay, isActive: Bool, drawsCursor: Bool) {
        let row = arrangement, colors = typesetter.colors(isActive: isActive)
        let frame = frame(x: x, y: y)
        // 备用屏的行 overflow: hidden，连光标一起裁；普通屏的墨迹可以伸到相邻的行里
        canvas.withClip(isAlternate ? frame.snapped : canvas.clip) {
            if let background = colors.resolve(content.background) { canvas.fill(frame.snapped, background) }
            let marks = overlay.isEmpty ? nil : RowMarks(overlay, on: row, text: rowText)
            RowPainter(row: row, colors: colors, marks: marks, x: frame.x, y: frame.y).paint(on: canvas)
            if drawsCursor, let cursor { paint(cursor, on: canvas, frame, colors) }
        }
    }

    /// 选中的文字垫底色的范围，(x, y) 同上；没有就是 nil
    public func selectedArea(x: Int, y: Int, overlay: RowOverlay) -> PixelRect? {
        var area: PixelRect?
        forEachSelectedText(x: x, y: y, overlay) { area = area?.union($1) ?? $1 }
        return area
    }

    /// 只画选中的文字，不带任何底色
    public func paintSelectedText(on canvas: Canvas, x: Int, y: Int, overlay: RowOverlay) {
        forEachSelectedText(x: x, y: y, overlay) { text, area in canvas.withClip(area) { text.paint(on: canvas) } }
    }

    private func forEachSelectedText(x: Int, y: Int, _ overlay: RowOverlay, _ body: (Stroke, PixelRect) -> Void) {
        let row = arrangement, frame = frame(x: x, y: y)
        guard let marks = RowMarks(overlay, on: row, text: rowText) else { return }
        RowPainter(row: row, colors: typesetter.colors(isActive: true), marks: marks, x: frame.x, y: frame.y).forEachSelectedText(body)
    }

    private func paint(_ cursor: RowCursor, on canvas: Canvas, _ row: LayoutRect, _ colors: RowColors) {
        let box = cursor.box.moved(x: row.x, y: row.y), pixels = box.snapped
        let top = Double(pixels.y) + cursor.shift, bottom = top + Double(pixels.height)
        // 完全盖住的那几排像素；上下边落在像素中间时，外面各还有一排只盖住一部分
        let inner = PixelRect(left: pixels.x, top: Int(top.rounded(.up)), right: pixels.right, bottom: Int(bottom.rounded(.down)))
        let isSharp = Double(inner.y) == top
        if isSharp { canvas.fill(inner, cursor.color) } else {
            canvas.fill(DeviceRect(x: Double(pixels.x), y: top, width: Double(pixels.width), height: Double(pixels.height)), cursor.color)
        }

        guard let glyph = cursor.glyph else { return }
        let painter = TextPainter(block: glyph.block, x: box.x + glyph.x, y: LayoutUnit(Int(((box.y + glyph.y).double + cursor.shift + 0.5).rounded(.down))),
                                  color: colors.page, decoration: nil, selectionColor: .clear, extendsSelection: false)
        func paintGlyph() { for index in glyph.block.layout.fragments.indices { painter.paint(index, marks: TextMarks(), on: canvas) } }
        canvas.withClip(inner, paintGlyph)
        if isSharp { return }
        canvas.withGroup(in: PixelRect(x: inner.x, y: inner.y - 1, width: inner.width, height: 1), opacity: Double(inner.y) - top, paintGlyph)
        canvas.withGroup(in: PixelRect(x: inner.x, y: inner.bottom, width: inner.width, height: 1), opacity: bottom - Double(inner.bottom), paintGlyph)
    }

    public func paintPreedit(on canvas: Canvas, x: Int, y: Int) {
        guard let preedit else { return }
        let row = frame(x: x, y: y), area = preedit.frame.moved(x: row.x, y: row.y), painter = painter(of: preedit, at: area)
        canvas.withClip(isAlternate ? row.snapped : canvas.clip) {
            canvas.fill(area.snapped, typesetter.colors(isActive: true).page)
            for index in preedit.block.layout.fragments.indices { painter.paint(index, marks: TextMarks(), on: canvas) }
        }
    }

    private func painter(of preedit: RowPreedit, at area: LayoutRect) -> TextPainter {
        let font = preedit.block.font, color = typesetter.colors(isActive: true).text
        let underline = TextDecoration(lines: .underline, style: .solid, color: color, fontSize: font.size, ascent: font.ascent)
        return TextPainter(block: preedit.block, x: area.x, y: area.y, color: color, decoration: underline, selectionColor: .clear, extendsSelection: false)
    }

    /// 预编辑文字画到哪为止，设备像素，相对行的左上角。g、j 这样的字，笔画会伸出它自己的框
    public var preeditInk: PixelRect? {
        guard let preedit else { return nil }
        let painter = painter(of: preedit, at: preedit.frame)
        let ink = preedit.block.layout.fragments.indices.reduce(preedit.frame.enclosing) { $0.union(painter.extent(of: $1, marks: TextMarks())) }.outset(by: 1)
        return isAlternate ? ink.intersection(frame(x: 0, y: 0).snapped) : ink
    }

    /// 墨迹可能超出行盒多少设备像素（上、下），局部重绘时要把相邻行一起画
    public var inkOverflow: (top: Int, bottom: Int) {
        if let known = knownInkOverflow { return known }
        let row = arrangement
        var top = 0, bottom = 0
        // 备用屏的行裁在自己的框里
        if !isAlternate {
            let ink = RowPainter(row: row, colors: typesetter.colors(isActive: true), marks: nil, x: .zero, y: .zero).inkBounds
            for area in [ink, cursor?.frame.enclosing, preeditInk].compactMap({ $0 }) where !area.isEmpty {
                // 字形边缘的平滑会比轮廓再多出一圈
                (top, bottom) = (max(top, 1 - area.y), max(bottom, area.bottom + 1 - row.height.ceilInt))
            }
        }
        knownInkOverflow = (top, bottom)
        return (top, bottom)
    }
}
