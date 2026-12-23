import CoreGraphics
import Raster
import RowLayout

/// 把当前状态变成一帧画面
extension TerminalSurface {
    /// 画布应有的大小（设备像素）：等于视口按缩放比取整
    public var pixelSize: (width: Int, height: Int) { container.viewport.pixelSize }

    /// 把 `region` 画到画布上，画布就是整个内容区（设备像素）。画的总是最近一次 `runFrame` 之后的样子
    public func paint(on canvas: Canvas, region: PixelRect) {
        guard let scene else { return }
        painter.paint(scene, on: canvas, region: region)
    }

    func makeScene(at time: Double) -> Scene {
        let range = selection.range
        let highlights = matchesInView()
        var pictures: [RowPicture] = []
        for index in rowsWithInkInView() {
            let row = rows.rows[index]
            var decoration = highlights[index] ?? RowPicture.Decoration()
            decoration.selection = range.flatMap { selection.overlay(ofRow: index, $0) }
            if let hoveredLink { decoration.links = hoveredLink.ranges(on: row) }
            pictures.append(picture(of: row, at: index, decoration, time))
        }
        return Scene(backdrop: .init(viewport: container.viewport, colors: colors, image: backgroundImage, paddingExtension: paddingExtension),
                     isActive: isFocused, rows: pictures, findBar: find.isOpen ? findBarPicture(caret: caretBlink) : nil, notice: noticeBox, generation: styleGeneration)
    }

    private func picture(of row: Row, at index: Int, _ decoration: RowPicture.Decoration, _ time: Double) -> RowPicture {
        let viewport = container.viewport, scale = viewport.scale
        func pixels(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale) }
        let cursor = row.box.cursorRect.map { RowPicture.Cursor(frame: pixels($0), text: row.box.cursorText, isVisible: isBlinkingPaused || cursorBlink?.isVisible(at: time) ?? true) }
        let ink = row.box.inkOverflow
        var composition: RowPicture.Preedit?
        if let frame = row.box.preeditRect, let ink = row.box.preeditInk { composition = .init(frame: pixels(frame), ink: ink, text: preedit) }
        return RowPicture(row: row, version: row.version, left: viewport.containerPixels.x, top: container.canvasTop(ofRow: index),
                          height: Int((row.box.height * scale).rounded(.up)), ink: (max(ink.top, rowOverhang), max(ink.bottom, rowOverhang)), decoration: decoration,
                          cursor: cursor, preedit: composition)
    }

    /// 视口外面的行，墨迹也可能伸进来
    private func rowsWithInkInView() -> Range<Int> {
        let visible = container.visibleRows
        return max(0, visible.lowerBound - Self.inkMargin)..<min(rows.rows.count, visible.upperBound + Self.inkMargin)
    }

    private static let inkMargin = 1

    private func matchesInView() -> [Int: RowPicture.Decoration] {
        guard find.isOpen, !find.session.matches.isEmpty else { return [:] }
        let visible = rowsWithInkInView()
        var found: [Int: RowPicture.Decoration] = [:]
        for (number, match) in find.session.matches.enumerated() {
            for span in match.spans where visible.contains(span.row) {
                let list = number == find.session.activeIndex ? \RowPicture.Decoration.activeMatches : \.matches
                found[span.row, default: .init()][keyPath: list].append(span.range)
            }
        }
        return found
    }

    func findBarPicture(caret blink: Blink?) -> FindBarPicture {
        let field = find.field, hasFocus = selection.isInFindField              // 焦点不在这里时，选区记着但不画
        return FindBarPicture(layout: find.layout, text: field.text, counter: find.counter, selected: hasFocus ? field.selection.range : 0..<0, marked: field.markedRange,
                              caret: blink?.isVisible(at: frameTime) == true ? field.selection.extent : nil, dropCaret: find.dropOffset, scroll: find.scroll, isActive: isFocused)
    }

    /// 查找框的插入点：有焦点、没选中东西时才有
    func updateCaretBlink(at time: Double) {
        guard find.isOpen, isFocused, !isBlinkingPaused, selection.isInFindField, !find.field.selection.isRange else { return caretBlink = nil }
        if caretBlink == nil || caretEdits != find.edits { caretBlink = Blink(start: time) }
        caretEdits = find.edits
    }
}
