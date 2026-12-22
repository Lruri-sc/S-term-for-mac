import Basics

/// 边不在整像素上的矩形，和 CSS 渐变
extension Canvas {
    /// 抗锯齿矩形，边上的覆盖率照 Skia 的算法
    public func fill(_ rect: DeviceRect, _ color: RGBA, opacity: Double = 1) {
        let paint = paint(color, opacity: opacity)
        guard !rect.isEmpty, paint.alpha > 0 else { return }
        let source = paint.components * paint.alpha
        fill(SmoothRect(rect, isMultisampled: isMultisampled ?? false)) { row, _, columns in
            PixelBlending.fill(row + columns.lowerBound, columns.count, paint)
        } edge: { _, _, _ in source }
    }

    /// 画一层渐变背景。CSS 里写在前面的层在上面，所以要从最后一层往前画
    public func fill(_ layer: BackgroundLayer, with gradient: Gradient, opacity: Double = 1) {
        let shape = SmoothRect(layer.rect, isMultisampled: isMultisampled ?? false)
        let visible = clip.intersection(shape.area)
        guard !layer.rect.isEmpty, !visible.isEmpty else { return }
        let (left, top) = (Int(layer.rect.x), Int(layer.rect.y))

        guard let color = gradient.onlyColor else {
            // 边距延色有几十上百种颜色，长度和窗口一样，只算看得见的那一段
            let ramp = GradientRamp(gradient, size: layer.size) {
                let paint = self.paint($0, opacity: opacity)
                return SIMD4<Float>(paint.components * paint.alpha)
            }
            let pattern = GradientPattern(ramp, gradient.shape, phase: layer.phase, columns: visible.x - left..<visible.right - left, rows: visible.y - top..<visible.bottom - top)
            return fill(shape, with: pattern, layer, tint: SIMD4(repeating: 1))
        }
        let paint = paint(color, opacity: opacity)
        // 不透明、边又都在整像素上：抖动和抗锯齿都不起作用
        if paint.isOpaque, gradient.isUniform, let pixels = layer.rect.wholePixels { return fill(pixels, color, opacity: opacity) }
        let source = SIMD4<Float>(paint.components * paint.alpha)
        guard gradient.isUniform else { return fill(shape, with: glyphs.patterns.pattern(gradient, layer), layer, tint: source) }
        fill(shape) { row, y, columns in
            PixelBlending.dithered(row, columns, y, source)
        } edge: { x, y, _ in
            SIMD4<Double>(GradientDither.apply(source, x, y))
        }
    }

    private func fill(_ shape: SmoothRect, with pattern: GradientPattern, _ layer: BackgroundLayer, tint: SIMD4<Float>) {
        let (left, top) = (Int(layer.rect.x), Int(layer.rect.y))
        var ramp = pattern.ramp
        fill(shape) { row, y, columns in
            for span in pattern.spans(row: y - top) {
                let visible = (span.start + left..<span.end + left).clamped(to: columns)
                if !visible.isEmpty { PixelBlending.dithered(row, visible, y, span.color * tint) }
            }
        } edge: { x, y, sample in
            SIMD4<Double>(GradientDither.apply(ramp.color(at: SIMD2<Float>(layer.phase + SIMD2(sample.u, sample.v))) * tint, x, y))
        }
    }

    /// 中间完全盖住的部分成段地交给 `interior`，边上一圈逐像素算，`edge` 给出那里的预乘颜色。`row` 指向画布这一行的第 0 列
    @inline(__always)
    private func fill(_ shape: SmoothRect, interior: (_ row: PixelBlending.Row, _ y: Int, _ columns: Range<Int>) -> Void,
                      edge: (_ x: Int, _ y: Int, _ sample: SmoothRect.Sample) -> SIMD4<Double>) {
        let area = clip.intersection(shape.area), solid = area.intersection(shape.solid)
        guard !area.isEmpty else { return }
        for y in area.y..<area.bottom {
            let row = target.pixel(area.x, y) - area.x
            func shade(_ columns: Range<Int>) {
                for x in columns {
                    row[x] = SmoothRect.shade(CollectionOfOne(shape), x, y, over: row[x]) { sample, below in
                        sample.coverage == 0 ? below : PixelBlending.blend(edge(x, y, sample), coverage: sample.coverage, over: below)
                    }
                }
            }
            guard !solid.isEmpty, y >= solid.y, y < solid.bottom else { shade(area.x..<area.right); continue }
            shade(area.x..<solid.x)
            interior(row, y, solid.x..<solid.right)
            shade(solid.right..<area.right)
        }
    }
}
