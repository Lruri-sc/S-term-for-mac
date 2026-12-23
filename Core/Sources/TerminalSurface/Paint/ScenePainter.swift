import Basics
import Raster
import RowLayout

/// 把一帧画面画到画布上：底图 → 正文 → 输入法预编辑 → 查找条 → 提示
final class ScenePainter {
    private let backdrop = Backdrop()
    private let typesetter: RowTypesetter

    init(typesetter: RowTypesetter) { self.typesetter = typesetter }

    /// 只画 `region` 里的部分
    func paint(_ scene: Scene, on canvas: Canvas, region: PixelRect) {
        canvas.withClip(region) {
            let container = scene.backdrop.viewport.containerPixels, backdrop = backdrop.backdrop(scene.backdrop, for: canvas)
            for area in margins(around: container, in: canvas.bounds) {
                switch backdrop {
                case .color(let color): canvas.fill(area, color)
                case .canvas(let page): canvas.copy(from: page, area, toX: area.x, y: area.y)
                }
            }
            canvas.paintLayer(in: container, over: backdrop) {
                let dirty = canvas.clip
                for row in scene.rows where !row.area(in: container).intersection(dirty).isEmpty {
                    row.row.box.paint(on: canvas, x: row.left, y: row.top, overlay: row.decoration.overlay, isActive: scene.isActive, drawsCursor: row.cursor?.isVisible ?? false)
                }
                // 预编辑文字盖在所有行上面
                for row in scene.rows where row.preedit != nil { row.row.box.paintPreedit(on: canvas, x: row.left, y: row.top) }
            }
            if let bar = scene.findBar, !bar.frame.intersection(canvas.clip).isEmpty {
                let colors = typesetter.selectionColors
                bar.paint(on: canvas, colors: scene.backdrop.colors, selectionColor: scene.isActive ? colors.active : colors.inactive)
            }
            if let box = scene.notice, !box.frame.intersection(canvas.clip).isEmpty { box.paint(on: canvas, colors: scene.backdrop.colors) }
        }
    }

    /// 容器四周的内边距
    private func margins(around container: PixelRect, in page: PixelRect) -> [PixelRect] {
        [PixelRect(left: page.x, top: page.y, right: page.right, bottom: container.y),
         PixelRect(left: page.x, top: container.bottom, right: page.right, bottom: page.bottom),
         PixelRect(left: page.x, top: container.y, right: container.x, bottom: container.bottom),
         PixelRect(left: container.right, top: container.y, right: page.right, bottom: container.bottom)]
    }
}
