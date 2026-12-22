import Basics
import Raster

/// 画一块文字里的字：装饰线、字、选区和查找高亮。先后次序照 Blink 的 TextFragmentPainter / HighlightPainter
struct TextPainter {
    let block: TextBlock
    /// 块的左上角在画布上的位置
    let x: LayoutUnit
    let y: LayoutUnit
    let color: RGBA
    let decoration: TextDecoration?
    let selectionColor: RGBA
    /// 选区越过这块文字的末尾时，后面要不要多垫一格
    let extendsSelection: Bool

    private var layout: InlineLayout { block.layout }

    func paint(_ index: Int, marks: TextMarks, on canvas: Canvas) {
        let fragment = layout.fragments[index]
        guard isPainted(fragment) else { return }
        let baseline = baseline(of: fragment)
        if marks.isEmpty { return paintPlain(index, fragment, baseline, canvas) }

        let selected = selectedPart(index, marks)
        // 查找和链接只认原文里的字，补出来的连字符不算
        let highlights = fragment.isHyphen ? [] : marks.highlights.filter { $0.range.overlaps(fragment.start..<fragment.end) }
        if highlights.isEmpty, selected == nil { return paintPlain(index, fragment, baseline, canvas) }
        if highlights.isEmpty, let selected, decoration == nil { return paintSelected(index, fragment, selected, baseline, canvas) }
        paintLayered(fragment, highlights, selected, baseline, canvas)
    }

    /// 原版给这截文字登记的绘制范围；带透明度时，超出它的墨迹会被切掉
    func extent(of index: Int, marks: TextMarks) -> PixelRect {
        let fragment = layout.fragments[index]
        guard isPainted(fragment) else { return PixelRect(x: 0, y: 0, width: 0, height: 0) }
        let area = inkOverflow(of: fragment, decoration).moved(x: x + fragment.x, y: y + fragment.top).enclosing
        return selectedPart(index, marks).map { area.union(selectionRect(fragment, $0)) } ?? area
    }

    /// 选中的部分垫底色的范围；没选中是 nil
    func selectedArea(of index: Int, marks: TextMarks) -> PixelRect? {
        let fragment = layout.fragments[index]
        return isPainted(fragment) ? selectedPart(index, marks).map { selectionRect(fragment, $0) } : nil
    }

    /// 文字框、字形轮廓、装饰线的并集，相对文字框的左上角。有东西伸出框外时四条边都先放大到整像素，然后才摆到画布上，
    /// 所以比直接在画布上取整可能再大一圈
    private func inkOverflow(of fragment: InlineLayout.Fragment, _ decoration: TextDecoration?) -> LayoutRect {
        let box = LayoutRect(x: .zero, y: .zero, width: fragment.width, height: fragment.height)
        guard let shape = fragment.shape, let font = fragment.font else { return box }
        let glyphs = shape.glyphRuns(x: .zero, in: nil)
        func ink(from x: Double) -> PixelRect {
            GlyphCache.shared.visualRect(of: glyphs, x: x, baseline: font.ascent, box: DeviceRect(x: x, y: 0, width: box.width.double, height: box.height.double), decoration: decoration)
        }
        let area = ink(from: 0)
        // 框的右边不在整像素上：从右边量一次，才知道最后那不满一个像素的地方有没有越界
        guard area.x < 0 || area.y < 0 || area.bottom > fragment.height.ceilInt || ink(from: -box.width.double).right > 0 else { return box }
        return LayoutRect(x: LayoutUnit(area.x), y: LayoutUnit(area.y), width: LayoutUnit(area.width), height: LayoutUnit(area.height))
    }

    /// 没有宽度也没有墨迹的一截（软连字符、零宽字符）原版整个跳过，选区在那里也不垫底色
    private func isPainted(_ fragment: InlineLayout.Fragment) -> Bool {
        fragment.shape != nil && (fragment.width > .zero || !inkOverflow(of: fragment, decoration).isEmpty)
    }

    private func baseline(of fragment: InlineLayout.Fragment) -> Int { (y + fragment.top).roundInt + (fragment.font?.ascent ?? 0) }

    private func selectedPart(_ index: Int, _ marks: TextMarks) -> SelectedPart? {
        guard let selection = marks.selection else { return nil }
        let fragment = layout.fragments[index]
        // 原版认的是看上去最右边的那一截；它要是从右到左的字，这一行就都不垫
        let endsLine = extendsSelection && layout.lines[fragment.line].fragments.upperBound == index + 1 && fragment.shape?.isRTL == false
        return SelectedPart(selection, in: fragment, isLastInLine: endsLine)
    }

    // MARK: 没有高亮

    private func paintPlain(_ index: Int, _ fragment: InlineLayout.Fragment, _ baseline: Int, _ canvas: Canvas) {
        if let decoration, let shape = fragment.shape {
            let left = (x + fragment.x).double, width = fragment.width.double
            canvas.drawLinesUnderText(decoration, x: left, baseline: baseline, width: width, avoiding: inkRuns(of: shape, fragment, from: .min, to: .max, relativeTo: .zero))
            draw(block.glyphs(ofFragment: index, origin: x), baseline, color, canvas)
            canvas.drawLineThroughText(decoration, x: left, baseline: baseline, width: width)
        } else {
            draw(block.glyphs(ofFragment: index, origin: x), baseline, color, canvas)
        }
    }

    private func draw(_ runs: [GlyphRun], _ baseline: Int, _ color: RGBA, _ canvas: Canvas) {
        for run in runs { canvas.draw(run, x: 0, baseline: Double(baseline), color: color) }
    }

    /// 下划线要让开的墨迹。left 是线的左端相对这截文字左边缘的位置
    private func inkRuns(of shape: ShapedText, _ fragment: InlineLayout.Fragment, from: Int, to: Int, relativeTo left: LayoutUnit) -> [GlyphRun] {
        shape.glyphRuns(x: -left) { index in
            guard index >= from, index < to else { return false }
            return fragment.isHyphen || TextDecoration.skipsInk(of: block.text.codepoint(at: index))
        }
    }

    // MARK: 只有选区

    /// 底色垫在选中的字下面、盖在没选中的字上面：相邻的字伸进来的笔画会被挡住
    private func paintSelected(_ index: Int, _ fragment: InlineLayout.Fragment, _ selected: SelectedPart, _ baseline: Int, _ canvas: Canvas) {
        guard let shape = fragment.shape else { return }
        let origin = x + fragment.x, background = selectionRect(fragment, selected)
        if !fragment.isHyphen {
            draw(shape.glyphRuns(x: origin) { $0 < selected.range.lowerBound }, baseline, color, canvas)
            draw(shape.glyphRuns(x: origin) { $0 >= selected.range.upperBound }, baseline, color, canvas)
        }
        canvas.fill(background, selectionColor)
        if fragment.isHyphen { return draw(block.glyphs(ofFragment: index, origin: x), baseline, color, canvas) }
        // 选区的边切在连字中间时整个连字都重画，除非这截文字的墨迹差不多全在选区里：那时原版走捷径，只画从选区里开始的字
        var range = shape.expandedToGlyphs(selected.range)
        if range != selected.range, background.outset(by: 1).contains(inkOverflow(of: fragment, nil).moved(x: origin, y: y + fragment.top).enclosing) { range = selected.range }
        draw(shape.glyphRuns(x: origin) { range.contains($0) }, baseline, color, canvas)
    }

    /// 选区底色和整行一样高，越过行尾时多垫一个空格宽
    private func selectionRect(_ fragment: InlineLayout.Fragment, _ selected: SelectedPart) -> PixelRect {
        var rect = layout.rect(of: fragment, from: selected.range.lowerBound, to: selected.range.upperBound, in: block.text)
        if selected.extendsLine { rect.width += LayoutUnit(fragment.font?.spaceWidth ?? 0) }
        let line = layout.lines[fragment.line]
        let top = min(rect.y, line.top), bottom = max(rect.bottom, line.bottom)
        (rect.y, rect.height) = (top, bottom - top)
        return rect.moved(x: x, y: y).snapped
    }

    // MARK: 几层高亮叠在一起

    /// 高亮边界之间的一段：这一段里生效的高亮都一样
    private struct Part {
        var range: Range<Int>
        /// 从下往上
        var highlights: [(kind: TextMarks.Highlight, range: Range<Int>)]
        var isSelected: Bool
        var isPlain: Bool { highlights.isEmpty && !isSelected }

        func foreground(_ base: RGBA) -> RGBA { highlights.reduce(base) { $1.kind.foreground ?? $0 } }
    }

    private func paintLayered(_ fragment: InlineLayout.Fragment, _ highlights: [(kind: TextMarks.Highlight, range: Range<Int>)], _ selected: SelectedPart?, _ baseline: Int, _ canvas: Canvas) {
        let parts = split(fragment, highlights, selected), ink = inkOverflow(of: fragment, decoration ?? linkLine(fragment, highlights, color))
        for kind in TextMarks.Highlight.allCases {
            guard let background = kind.background else { continue }
            for range in TextPainter.merged(parts.filter { $0.highlights.contains { $0.kind == kind } }.map(\.range)) {
                canvas.fill(rect(fragment, range).snapped, background)
            }
        }
        if let selected { canvas.fill(selectionRect(fragment, selected), selectionColor) }
        for part in parts { paint(part, of: fragment, ink.moved(x: x + fragment.x, y: y + fragment.top), baseline, canvas) }
    }

    /// 悬停的链接下面那条线
    private func linkLine(_ fragment: InlineLayout.Fragment, _ highlights: [(kind: TextMarks.Highlight, range: Range<Int>)], _ color: RGBA) -> TextDecoration? {
        guard let font = fragment.font, highlights.contains(where: { $0.kind == .link }) else { return nil }
        return TextDecoration(lines: .underline, style: .solid, color: color, fontSize: font.size, ascent: font.ascent)
    }

    private func split(_ fragment: InlineLayout.Fragment, _ highlights: [(kind: TextMarks.Highlight, range: Range<Int>)], _ selected: SelectedPart?) -> [Part] {
        guard fragment.start < fragment.end else { return [Part(range: fragment.start..<fragment.end, highlights: [], isSelected: selected != nil)] }
        let whole = fragment.start..<fragment.end
        let clamped = highlights.map { (kind: $0.kind, range: $0.range.clamped(to: whole)) }
        var cuts: Set<Int> = [whole.lowerBound, whole.upperBound]
        for range in clamped.map(\.range) + [selected?.range].compactMap({ $0 }) { cuts.formUnion([range.lowerBound, range.upperBound]) }
        let sorted = cuts.sorted()
        return zip(sorted, sorted.dropFirst()).map { from, to in
            Part(range: from..<to, highlights: clamped.filter { $0.range.contains(from) }, isSelected: selected?.range.contains(from) ?? false)
        }
    }

    /// 首尾相接的合成一段，中间才不会因为各自取整露出缝
    private static func merged(_ ranges: [Range<Int>]) -> [Range<Int>] {
        ranges.reduce(into: []) { out, range in
            if let last = out.last, last.upperBound == range.lowerBound { out[out.count - 1] = last.lowerBound..<range.upperBound } else { out.append(range) }
        }
    }

    private func rect(_ fragment: InlineLayout.Fragment, _ range: Range<Int>) -> LayoutRect {
        layout.rect(of: fragment, from: range.lowerBound, to: range.upperBound, in: block.text).moved(x: x, y: y)
    }

    private func partRect(_ fragment: InlineLayout.Fragment, _ range: Range<Int>) -> LayoutRect {
        layout.partRect(of: fragment, range, in: block.text).moved(x: x, y: y)
    }

    /// ink 是整截文字的墨迹范围：每一小段都裁在它的上下边里，字体平滑多出来的那一圈会被切掉
    private func paint(_ part: Part, of fragment: InlineLayout.Fragment, _ ink: LayoutRect, _ baseline: Int, _ canvas: Canvas) {
        guard let shape = fragment.shape else { return }
        let area = partRect(fragment, part.range)
        let foreground = part.foreground(color)
        var lines: [(decoration: TextDecoration, range: Range<Int>)] = []
        if var own = decoration {
            if !part.isPlain { own.color = foreground }
            lines.append((own, fragment.start..<fragment.end))
        }
        if let line = linkLine(fragment, part.highlights, foreground), let link = part.highlights.first(where: { $0.kind == .link }) { lines.append((line, link.range)) }

        let lineClip = PixelRect(left: area.x.roundInt, top: ink.y.roundInt, right: area.right.roundInt, bottom: ink.bottom.roundInt)
        for kind in [TextDecoration.Lines.underline, .overline] { draw(kind, of: lines, in: part, lineClip, fragment, shape, baseline, canvas) }

        // 字形可能伸出自己那一格：一截文字的两头放宽到墨迹为止，中间按整像素往外裁。
        // 右端照搬原版算错的地方：它把墨迹右边到文字框左边的距离直接当宽度，字往左伸出多少，右端就少画多少
        let left = part.range.lowerBound == fragment.start ? ink.x : area.x
        let right = part.range.upperBound == fragment.end ? left + (ink.right - x - fragment.x) : area.right
        canvas.withClip(PixelRect(left: left.floorInt, top: ink.y.roundInt, right: right.ceilInt, bottom: ink.bottom.roundInt)) {
            let whole = fragment.isHyphen ? nil : shape.expandedToGlyphs(part.range)
            draw(shape.glyphRuns(x: x + fragment.x) { whole?.contains($0) ?? true }, baseline, foreground, canvas)
        }

        draw(.lineThrough, of: lines, in: part, lineClip, fragment, shape, baseline, canvas)
    }

    /// 线按它自己的整段范围画，再裁到这一小段里：点线、波浪线的相位才接得上
    private func draw(_ kind: TextDecoration.Lines, of lines: [(decoration: TextDecoration, range: Range<Int>)], in part: Part, _ clip: PixelRect,
                      _ fragment: InlineLayout.Fragment, _ shape: ShapedText, _ baseline: Int, _ canvas: Canvas) {
        let present = lines.filter { $0.decoration.lines.contains(kind) }
        guard !present.isEmpty else { return }
        canvas.withClip(clip) {
            for (decoration, range) in present {
                var decoration = decoration
                decoration.lines = kind
                let span = partRect(fragment, range)
                if kind == .lineThrough {
                    canvas.drawLineThroughText(decoration, x: span.x.double, baseline: baseline, width: span.width.double)
                } else {
                    let ink = inkRuns(of: shape, fragment, from: part.range.lowerBound, to: part.range.upperBound, relativeTo: span.x - x - fragment.x)
                    canvas.drawLinesUnderText(decoration, x: span.x.double, baseline: baseline, width: span.width.double, avoiding: ink)
                }
            }
        }
    }
}

extension Array where Element == UInt16 {
    /// index 处的码点；落单的半个代理对就是它自己
    func codepoint(at index: Int) -> UInt32 {
        let unit = UInt32(self[index])
        if unit & 0xfc00 == 0xd800, index + 1 < count, self[index + 1] & 0xfc00 == 0xdc00 {
            return 0x10000 + (unit - 0xd800) << 10 + (UInt32(self[index + 1]) - 0xdc00)
        }
        return unit
    }
}
