import Basics
import Raster

/// 把排好的一行画出来。先后次序照 CSS 的层叠规则：行底色 → 不带透明度的行内内容，从左到右一格格来，
/// 后面的底色会盖住前面伸过来的笔画 → 带透明度的和绝对定位的，按文字顺序各自成一层
struct RowPainter {
    let row: RowArrangement
    let colors: RowColors
    /// 选区、查找命中、链接；没有就是 nil，省掉逐节点的计算
    let marks: RowMarks?
    /// 行的左上角在画布上的位置
    let x: LayoutUnit
    let y: LayoutUnit

    /// SGR 2
    private static let dimOpacity = 0.6

    func paint(on canvas: Canvas) {
        switch row.content.layout {
        case .empty: paintFlow([.plain], canvas)
        case .flow(let nodes): paintFlow(nodes.map(\.style), canvas)
        case .anchored(let nodes): for (index, node) in nodes.enumerated() { paint(node, index, canvas) }
        }
    }

    /// 流式行里文字的墨迹（含装饰线）外框：符号、手写体的笔画常常伸出行盒。锚定行的每一段都裁在框里，伸不出去
    var inkBounds: PixelRect? {
        guard let flow = row.flow, case .flow(let nodes) = row.content.layout else { return nil }
        var bounds: PixelRect?
        forEachBox(flow.layout.fragments) { box in
            strokes(ofBox: box, nodes[flow.layout.fragments[box.lowerBound].node].style) { stroke in
                let area = extent(of: stroke)
                bounds = bounds?.union(area) ?? area
            }
        }
        return bounds
    }

    /// 选中的文字一截一截地给出来，连同它垫底色的范围
    func forEachSelectedText(_ body: (_ text: Stroke, _ area: PixelRect) -> Void) {
        func visit(_ stroke: Stroke, in frame: PixelRect?) {
            guard case .text(let painter, let fragment, let marks) = stroke, let area = painter.selectedArea(of: fragment, marks: marks) else { return }
            body(.text(painter, fragment: fragment, marks: TextMarks()), frame.map(area.intersection) ?? area)
        }
        func visitFlow(_ styles: [CellStyle]) {
            guard let fragments = row.flow?.layout.fragments else { return }
            forEachBox(fragments) { box in strokes(ofBox: box, styles[fragments[box.lowerBound].node]) { visit($0, in: nil) } }
        }
        switch row.content.layout {
        case .empty: visitFlow([.plain])
        case .flow(let nodes): visitFlow(nodes.map(\.style))
        case .anchored(let nodes):
            for (index, node) in nodes.enumerated() {
                let frame = row.frame(ofAnchored: node).moved(x: x, y: y), block = row.place(of: index).block, style: CellStyle
                switch node.kind {
                case .run(let own, _), .glyph(let own, _): style = own
                case .shape: style = .hidden
                }
                for fragment in block.layout.fragments.indices {
                    visit(text(block, fragment, style, frame.x, frame.y, marks(of: index), extendsSelection: true), in: frame.snapped)
                }
            }
        }
    }

    /// 原版给这一笔登记的绘制范围；带透明度时，超出它的墨迹会被切掉
    private func extent(of stroke: Stroke) -> PixelRect {
        switch stroke {
        case .fill(let area, _): return area
        case .text(let painter, let fragment, let marks): return painter.extent(of: fragment, marks: marks)
        case .gradient: return PixelRect(x: 0, y: 0, width: 0, height: 0)       // 只在锚定的图形格子里有，那里按格子裁
        }
    }

    // MARK: 流式行

    private func paintFlow(_ styles: [CellStyle], _ canvas: Canvas) {
        guard let flow = row.flow else { return }
        let fragments = flow.layout.fragments
        forEachBox(fragments) { box in
            let node = fragments[box.lowerBound].node
            if !styles[node].isDim { strokes(ofBox: box, styles[node]) { $0.paint(on: canvas) } }
        }
        for node in styles.indices where styles[node].isDim {
            var own: [Stroke] = []
            forEachBox(fragments) { box in
                if fragments[box.lowerBound].node == node { strokes(ofBox: box, styles[node]) { own.append($0) } }
            }
            let area = own.reduce(PixelRect(x: 0, y: 0, width: 0, height: 0)) { $0.union(extent(of: $1)) }
            canvas.withGroup(in: area, opacity: RowPainter.dimOpacity) { own.forEach { $0.paint(on: canvas) } }
        }
    }

    /// 同一行里挨着的、属于同一个节点的几截是一个盒子，底色连着铺
    private func forEachBox(_ fragments: [InlineLayout.Fragment], _ body: (Range<Int>) -> Void) {
        var start = 0
        while start < fragments.count {
            var end = start + 1
            while end < fragments.count, fragments[end].node == fragments[start].node, fragments[end].line == fragments[start].line { end += 1 }
            body(start..<end)
            start = end
        }
    }

    private func strokes(ofBox box: Range<Int>, _ style: CellStyle, _ emit: (Stroke) -> Void) {
        guard let flow = row.flow else { return }
        let first = flow.layout.fragments[box.lowerBound]
        if let symbol = row.symbol(first.node) {
            if let background = colors.resolve(style.background) { emit(.fill(first.rect.moved(x: x, y: y).snapped, background)) }
            return emit(text(symbol, 0, style, x + first.x, y + first.top, marks(of: first.node), extendsSelection: false))
        }
        if let background = colors.resolve(style.background) {
            var area = first.rect
            area.width = flow.layout.fragments[box.upperBound - 1].right - area.x
            emit(.fill(area.moved(x: x, y: y).snapped, background))
        }
        for index in box { emit(text(flow, index, style, x, y, marks(of: first.node), extendsSelection: true)) }
    }

    private func marks(of node: Int) -> TextMarks { marks?[node] ?? TextMarks() }

    private func text(_ block: TextBlock, _ fragment: Int, _ style: CellStyle, _ x: LayoutUnit, _ y: LayoutUnit, _ marks: TextMarks, extendsSelection: Bool) -> Stroke {
        let font = block.layout.fragments[fragment].font ?? block.font
        return .text(TextPainter(block: block, x: x, y: y, color: colors.foreground(of: style), decoration: colors.decoration(of: style, font: font),
                                 selectionColor: colors.selection, extendsSelection: extendsSelection), fragment: fragment, marks: marks)
    }

    // MARK: 锚定行

    private func paint(_ node: AnchoredNode, _ index: Int, _ canvas: Canvas) {
        let frame = row.frame(ofAnchored: node).moved(x: x, y: y), marks = marks(of: index)
        var opacity = 1.0
        var background: RGBA?
        var layers: [Stroke] = []
        var textStyle: CellStyle?
        switch node.kind {
        case .run(let style, _), .glyph(let style, _):
            if style.isDim { opacity = RowPainter.dimOpacity }
            background = colors.resolve(style.background)
            textStyle = style
        case .shape(let shape, let foreground, let alpha, let ground, let shade):
            opacity = shade
            background = colors.resolve(ground)
            var color = colors.resolve(foreground) ?? colors.text
            color.a *= alpha
            layers = strokes(of: shape, in: frame, color)
            // 图形格子里的字是透明的，只在选中、查找命中时才露出来
            if !marks.isEmpty { textStyle = .hidden }
        }
        let clip = frame.snapped, block = row.place(of: index).block
        /// 有从右到左的字时，一段会分成好几截
        func forEachStroke(_ body: (Stroke) -> Void) {
            guard let textStyle else { return }
            for fragment in block.layout.fragments.indices { body(text(block, fragment, textStyle, frame.x, frame.y, marks, extendsSelection: true)) }
        }
        func paintContent() {
            if let background { canvas.fill(clip, background) }
            for layer in layers { layer.paint(on: canvas) }
            // 底色和图形本来就不出框，要裁的只有文字
            canvas.withClip(clip) { forEachStroke { $0.paint(on: canvas) } }
        }
        if opacity == 1 { return paintContent() }
        // 格子里总有文字（图形格子的是透明的），所以带透明度的一定单独成一层，不会并进唯一的那一笔里
        var area = clip
        if background == nil, layers.isEmpty {
            var ink = PixelRect(x: 0, y: 0, width: 0, height: 0)
            forEachStroke { ink = ink.union(extent(of: $0)) }
            area = ink.intersection(clip)
        }
        canvas.withGroup(in: area, opacity: opacity, paintContent)
    }

    /// CSS 里先写的层在上面，所以倒着来
    private func strokes(of shape: AnchoredNode.Shape, in frame: LayoutRect, _ color: RGBA) -> [Stroke] {
        let length = row.fonts.typesetter.length
        func layer(_ x: Double, _ y: Double, _ width: LayoutUnit, _ height: LayoutUnit, _ gradient: Gradient) -> Stroke {
            .gradient(BackgroundLayer(boxX: frame.x, boxY: frame.y, boxWidth: frame.width, boxHeight: frame.height,
                                      offsetX: length(x), offsetY: length(y), width: width, height: height), gradient)
        }
        switch shape {
        case .none: return []
        case .layers(let rects):
            let gradient = Gradient.solid(color)
            return rects.reversed().map { layer($0.x, $0.y, length($0.width), length($0.height), gradient) }
        case .dots(let diameter, let origins):
            let dot = Gradient(.circle, [.init(color, fraction: 0), .init(color, fraction: 0.49), .init(.clear, fraction: 0.51)])
            return origins.reversed().map { layer($0.x, $0.y, length(diameter), length(diameter), dot) }
        case .diagonals(let rising, let falling, let halfWidth):
            let half = halfWidth * row.fonts.typesetter.devicePixelRatio
            let stops = [Gradient.Stop(.clear, fraction: 0.5, pixels: -half), .init(color, fraction: 0.5, pixels: -half), .init(color, fraction: 0.5, pixels: half), .init(.clear, fraction: 0.5, pixels: half)]
            let shapes = (falling ? [Gradient.Shape.toBottomRight] : []) + (rising ? [.toTopRight] : [])
            return shapes.map { layer(0, 0, frame.width, frame.height, Gradient($0, stops)) }
        }
    }
}

private extension CellStyle {
    /// 图形格子里的字：占着位置，但看不见
    static let hidden: CellStyle = {
        var style = CellStyle()
        style.isInvisible = true
        return style
    }()
}
