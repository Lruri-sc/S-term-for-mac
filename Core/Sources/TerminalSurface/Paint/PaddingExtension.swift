import Basics
import Raster
import RowLayout
import TerminalEngine

/// 边距延色：全屏程序（btop、带配色的 vim）把每一格都刷成自己的底色时，窗口四周的内边距和凑不满一格的余量
/// 会露出一圈白框。把最外圈格子的底色向外延伸：上下边按列、左右边按行，四角跟着角上那格；
/// 默认底色的格子保持透明，所以普通 shell 界面一个像素都不变。
///
/// 四层渐变叠着画，左右两条在上面。长度都是 CSS px，写进样式时保留两位小数。
struct PaddingExtension: Equatable {
    private struct Band: Equatable {
        let gradient: Gradient
        let x: Double, y: Double
    }

    /// 左右两条的宽、上下两条的高，另一个方向都铺满窗口。空的 = 没写对，浏览器整条不认
    private struct Sizes: Equatable {
        let left, right, top, bottom: Double

        func band(_ index: Int, in viewport: Viewport) -> (width: Double, height: Double) {
            index < 2 ? ([left, right][index], viewport.height) : (viewport.width, [top, bottom][index - 2])
        }
    }

    private let bands: [Band]
    private let sizes: Sizes?

    /// 四周一圈格子全是默认底色时没有。`previous` 是正画着的那一份
    init?(_ buffer: BufferView, cols: Int, rows: Int, in container: ScrollContainer, metrics: GridMetrics, palette: Palette, page: PageColors, replacing previous: PaddingExtension?) {
        container.layoutIfNeeded()
        guard !container.rows.rows.isEmpty else { return nil }
        func background(_ line: BufferLine?, _ x: Int) -> CellColor {
            line.flatMap { x < $0.length ? palette.colors(of: $0.attributes(x)).background : nil } ?? .unset
        }
        let lines = (0..<rows).map { buffer.getLine(buffer.baseY + $0) }
        let top = (0..<cols).map { background(lines[0], $0) }, bottom = (0..<cols).map { background(lines[rows - 1], $0) }
        let left = lines.map { background($0, 0) }, right = lines.map { background($0, cols - 1) }
        guard [top, bottom, left, right].contains(where: { $0.contains { $0 != .unset } }) else { return nil }

        let viewport = container.viewport, box = viewport.container
        var rowTops: [Double] = []
        for y in 0..<rows {
            let index = buffer.baseY + y
            if index < container.rows.placedCount {
                rowTops.append(container.origin(ofRow: index).y - container.rows.rows[index].box.margin)
            } else {
                rowTops.append(rowTops.last.map { $0 + metrics.rowHeight } ?? box.minY)
            }
        }
        let columnLefts = (0..<cols).map { box.minX + Double($0) * metrics.columnWidth }
        let gridRight = box.minX + Double(cols) * metrics.columnWidth
        let gridTop = rowTops[0], gridBottom = rowTops[rows - 1] + metrics.rowHeight
        rowTops[0] = 0                             // 左右两条整高：四角就跟着角上那格

        func gradient(_ shape: Gradient.Shape, _ colors: [CellColor], _ positions: [Double], end: Double) -> Gradient {
            var stops: [Gradient.Stop] = []
            var index = 0
            while index < colors.count {
                let next = colors[index...].firstIndex { $0 != colors[index] }
                for edge in [positions[index], next.map { positions[$0] } ?? end] {
                    stops.append(.init(page.resolve(colors[index]), pixels: JSNumber.rounded(edge, 2) * viewport.scale))
                }
                index = next ?? colors.count
            }
            return Gradient(shape, stops)
        }
        let rounded = { JSNumber.rounded($0, 2) }
        bands = [
            Band(gradient: gradient(.toBottom, left, rowTops, end: viewport.height), x: 0, y: 0),
            Band(gradient: gradient(.toBottom, right, rowTops, end: viewport.height), x: rounded(gridRight), y: 0),
            Band(gradient: gradient(.toRight, top, columnLefts, end: gridRight), x: 0, y: 0),
            Band(gradient: gradient(.toRight, bottom, columnLefts, end: gridRight), x: 0, y: rounded(gridBottom))
        ]
        let topHeight = rounded(gridTop)
        // 屏幕第一行折行折到了视口上方时高度是负的，整条 background-size 作废，浏览器接着用上一次的
        sizes = topHeight < 0 ? previous?.sizes
            : Sizes(left: rounded(box.minX), right: rounded(max(0, viewport.width - gridRight)),
                    top: topHeight, bottom: rounded(max(0, viewport.height - gridBottom)))
    }

    /// 盖住了哪些地方。行距、列宽取不到整像素，往外多算一圈
    func coverage(in viewport: Viewport) -> [PixelRect] {
        guard let sizes else { return [viewport.pixelBounds] }
        return bands.enumerated().map { index, band in
            let scale = viewport.scale, size = sizes.band(index, in: viewport)
            return PixelRect(left: Int((band.x * scale).rounded(.down)) - 1, top: Int((band.y * scale).rounded(.down)) - 1,
                             right: Int(((band.x + size.width) * scale).rounded(.up)) + 1, bottom: Int(((band.y + size.height) * scale).rounded(.up)) + 1)
        }
    }

    /// `fallback` 是没有尺寸时每一层铺多大：背景图的大小，没有背景图就是整页
    func paint(on canvas: Canvas, viewport: Viewport, fallback: (width: Double, height: Double)?) {
        let page = viewport.pixelSize
        func length(_ css: Double) -> LayoutUnit { LayoutUnit(Double(Float(css * viewport.scale))) }
        for (index, band) in bands.enumerated().reversed() {
            let size = sizes?.band(index, in: viewport) ?? fallback ?? (viewport.width, viewport.height)
            canvas.fill(BackgroundLayer(boxX: .zero, boxY: .zero, boxWidth: LayoutUnit(page.width), boxHeight: LayoutUnit(page.height),
                                        offsetX: length(band.x), offsetY: length(band.y), width: length(size.width), height: length(size.height)), with: band.gradient)
        }
    }
}
