import CoreGraphics
import InputLogic
import Raster
import RowLayout

/// 文件、文字拖进来，选中的文字拖出去
extension TerminalSurface {
    // MARK: 拖进来

    /// 放在这里会怎样
    public enum DropEffect { case none, copy, move }

    /// 拖着东西经过：终端里什么都收，查找框里只收文字（画出会插在哪），别处一概不收。
    /// `mayMove`：来源允许挪走，用户也没有按着 Option。查找框里选中的字在框里拖就是挪地方，还没拖出那一段时放下什么都不做
    public func dragOver(x: Double, y: Double, hasFiles: Bool, mayMove: Bool) -> DropEffect {
        let isOverInput = !hasFiles && find.part(atX: x, y: y) == .input && !(isDraggingFieldText && selection.contains(atX: x, y: y))
        setDropOffset(isOverInput ? find.fieldOffset(atX: x, y: y) : nil)
        if isOverInput { return mayMove && isDraggingFieldText ? .move : .copy }
        return isOverTerminal(x, y) ? .copy : .none
    }

    /// 拖着的东西离开了
    public func dragLeft() { setDropOffset(nil) }

    private func setDropOffset(_ offset: Int?) {
        guard offset != find.dropOffset else { return }
        find.dropOffset = offset
        requestFrame()
    }

    /// 文件和文字都有时用文件。`moving`：`dragOver` 说的是挪过去
    public func drop(paths: [String], text: String?, x: Double, y: Double, moving: Bool = false) {
        dragLeft()
        let dropped = Array((text ?? "").utf16)
        if find.part(atX: x, y: y) == .input {
            guard paths.isEmpty, let text = InputFieldText.flattened(dropped) else { return }
            let offset = find.fieldOffset(atX: x, y: y), isWord = selection.fieldGranularity == .word
            selection.focusFindField()
            find.edit { if moving { $0.moveSelection(to: offset, isWord: isWord) } else { $0.drop(text, at: offset) } }
            requestFrame()
        } else if isOverTerminal(x, y) {
            let text = ShellPath.commandLineText(forDroppedPaths: paths.map { Array($0.utf16) }, bracketed: terminal.modes.bracketedPasteMode) ?? dropped
            guard !text.isEmpty else { return }
            pasteToTerminal(text)
            reclaimKeyboard()
        }
    }

    // MARK: 拖出去

    func beginDragOut() {
        settleRows()
        isDraggingFieldText = selection.isInFindField
        let text = isDraggingFieldText ? find.selectedText : selection.plainText, press = selection.press?.point
        selection.cancelPress()
        clickTarget = nil
        guard !text.isEmpty, let press, let pointerLocation, let (image, area) = dragImage() else { return }
        // 图跟着指针从按下的地方挪过来。和浏览器一样，按在图上哪里只精确到整点
        let scale = container.viewport.scale
        func origin(_ pointer: Double, _ press: Double, _ edge: Int) -> Double { pointer - (press - Double(edge) / scale).rounded(.down) }
        let frame = CGRect(x: origin(pointerLocation.x, press.x, area.x), y: origin(pointerLocation.y, press.y, area.y),
                           width: (Double(area.width) / scale).rounded(.down), height: (Double(area.height) / scale).rounded(.down))
        host?.surface(self, dragOut: String(decoding: text, as: UTF16.self), image: image, frame: frame)
    }

    /// 从选区里拖出文字这件事结束了。拖放期间系统接管了鼠标，收不到松开
    public func dragOutEnded() {
        isDraggingFieldText = false
        selection.cancelPress()
        clickTarget = nil
    }

    /// 跟着指针的图：看得见的那部分选中的文字，淡一些，没有底色。大小和选区一样
    private func dragImage() -> (image: CGImage, area: PixelRect)? {
        if isDraggingFieldText {
            let bar = findBarPicture(caret: nil), area = bar.selectedArea
            return draw(area) { canvas in canvas.withClip(area) { bar.paintText(on: canvas, color: colors.text) } }
        }
        guard let range = selection.range else { return nil }
        let left = container.viewport.containerPixels.x
        let parts = container.visibleRows.compactMap { index in
            selection.overlay(ofRow: index, range).map { (box: rows.rows[index].box, top: container.canvasTop(ofRow: index), overlay: RowPicture.Decoration(selection: $0).overlay) }
        }
        let areas = parts.compactMap { $0.box.selectedArea(x: left, y: $0.top, overlay: $0.overlay) }
        guard let first = areas.first else { return nil }
        return draw(areas.dropFirst().reduce(first) { $0.union($1) }.intersection(container.viewport.containerPixels)) { canvas in
            for part in parts { part.box.paintSelectedText(on: canvas, x: left, y: part.top, overlay: part.overlay) }
        }
    }

    private static let dragImageOpacity = 0.75

    private func draw(_ area: PixelRect, _ paint: (Canvas) -> Void) -> (image: CGImage, area: PixelRect)? {
        guard !area.isEmpty else { return nil }
        let size = container.viewport.pixelSize, page = Canvas(width: size.width, height: size.height), canvas = Canvas(width: area.width, height: area.height)
        page.withGroup(in: area, opacity: Self.dragImageOpacity) { paint(page) }
        canvas.copy(from: page, area, toX: 0, y: 0)
        return canvas.makeImage().map { ($0, area) }
    }
}
