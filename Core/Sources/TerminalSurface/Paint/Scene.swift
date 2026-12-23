import Basics
import CoreGraphics
import Raster
import RowLayout

/// 一帧画面的全部内容。和上一帧比一比就知道哪里要重画，单凭它也能把任意一块画出来
struct Scene {
    var backdrop: Backdrop.Content
    /// 窗口有没有焦点，决定选中部分的颜色
    var isActive: Bool
    /// 看得见的行，从上到下
    var rows: [RowPicture]
    var findBar: FindBarPicture?
    var notice: NoticeBox?
    /// 字体、颜色换过之后，内容一样也要全部重画
    var generation: Int

    private var viewport: Viewport { backdrop.viewport }

    /// 比 `old` 变了的地方
    func changes(since old: Scene?) -> [PixelRect] {
        guard let old, old.viewport == viewport, old.generation == generation,
              old.backdrop.colors == backdrop.colors, old.backdrop.image == backdrop.image else { return [viewport.pixelBounds] }
        var region = Bands(bounds: viewport.pixelBounds)
        if old.backdrop.paddingExtension != backdrop.paddingExtension {
            for content in [old.backdrop, backdrop] {
                content.paddingExtension?.coverage(in: viewport).forEach { region.insert($0) }
            }
        }
        for change in rowChanges(since: old) { region.insert(change.intersection(viewport.containerPixels)) }
        if old.findBar != findBar {
            for bar in [old.findBar, findBar] { if let bar { region.insert(bar.frame) } }
        }
        if old.notice != notice {
            for box in [old.notice, notice] { if let box { region.insert(box.frame) } }
        }
        return region.rects
    }

    private func rowChanges(since old: Scene) -> [PixelRect] {
        var changes: [PixelRect] = []
        let width = viewport.containerPixels
        var previous = Dictionary(uniqueKeysWithValues: old.rows.map { ($0.id, $0) })
        for row in rows {
            guard let before = previous.removeValue(forKey: row.id) else { changes.append(row.area(in: width)); continue }
            if !row.hasSameBody(as: before) || (old.isActive != isActive && row.decoration.selection != nil) {
                changes += [before.area(in: width), row.area(in: width)]
            } else {
                if row.cursor != before.cursor { changes += [before.cursorArea, row.cursorArea].compactMap { $0 } }
                if row.preedit != before.preedit { changes += [before.preeditArea, row.preeditArea].compactMap { $0 } }
            }
        }
        return changes + previous.values.map { $0.area(in: width) }
    }
}

/// 一帧里的一行
struct RowPicture {
    /// 叠在这一行上面画的东西
    struct Decoration: Equatable {
        struct Selection: Equatable { var start: RowPosition?; var end: RowPosition? }
        var selection: Selection?
        var matches: [Range<Int>] = []
        var activeMatches: [Range<Int>] = []
        var links: [Range<Int>] = []

        var overlay: RowOverlay {
            var overlay = RowOverlay()
            overlay.selection = selection.map { .init(start: $0.start, end: $0.end) }
            (overlay.matches, overlay.activeMatches, overlay.links) = (matches, activeMatches, links)
            return overlay
        }
    }

    struct Cursor: Equatable {
        /// 相对行的左上角，设备像素
        let frame: CGRect
        let text: [UInt16]
        let isVisible: Bool
    }

    struct Preedit: Equatable {
        let frame: CGRect
        /// 连同伸出框外的笔画
        let ink: PixelRect
        let text: [UInt16]
    }

    let row: Row
    let version: Int
    /// 这一行 border box 的左上角和高，画布上的设备像素
    let left: Int
    let top: Int
    let height: Int
    /// 墨迹伸出去多少
    let ink: (top: Int, bottom: Int)
    let decoration: Decoration
    let cursor: Cursor?
    let preedit: Preedit?

    var id: Int { row.id }

    func hasSameBody(as other: RowPicture) -> Bool {
        version == other.version && left == other.left && top == other.top && height == other.height && decoration == other.decoration
    }

    /// 整行连同伸出去的墨迹
    func area(in container: PixelRect) -> PixelRect {
        PixelRect(left: container.x, top: top - ink.top, right: container.right, bottom: top + height + ink.bottom)
    }

    /// 光标的框先对齐到整像素再画，可能比 `frame` 往外偏一点
    var cursorArea: PixelRect? { cursor.map { area(of: $0.frame.insetBy(dx: -1, dy: -1)) } }
    var preeditArea: PixelRect? { preedit.map { PixelRect(x: left + $0.ink.x, y: top + $0.ink.y, width: $0.ink.width, height: $0.ink.height) } }

    private func area(of rect: CGRect) -> PixelRect {
        PixelRect(left: left + Int(rect.minX.rounded(.down)), top: top + Int(rect.minY.rounded(.down)),
                  right: left + Int(rect.maxX.rounded(.up)), bottom: top + Int(rect.maxY.rounded(.up)))
    }
}

/// 要重画的地方。行基本都是满宽的横条，挨着的并起来，滚动一屏时就只剩一块
private struct Bands {
    let bounds: PixelRect
    private(set) var rects: [PixelRect] = []

    init(bounds: PixelRect) { self.bounds = bounds }

    mutating func insert(_ rect: PixelRect) {
        let rect = rect.intersection(bounds)
        guard !rect.isEmpty else { return }
        if let index = rects.lastIndex(where: { $0.x == rect.x && $0.right == rect.right && $0.y <= rect.bottom && rect.y <= $0.bottom }) {
            rects[index] = rects[index].union(rect)
        } else {
            rects.append(rect)
        }
    }
}
