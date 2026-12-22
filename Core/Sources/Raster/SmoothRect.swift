/// Skia 画抗锯齿矩形（AnalyticRRect）的取值。不算面积：覆盖率来自像素中心到边的距离；
/// 矩形外面还镶着一圈 1 像素宽的过渡带，带里的贴图坐标停在边上不再往外走。
struct SmoothRect {
    /// 一个采样点上的覆盖率，和去哪里取贴图（相对矩形左上角）
    struct Sample: Equatable {
        var coverage: Double
        var u: Double, v: Double
    }

    private let left: Double, top: Double, right: Double, bottom: Double
    private let scale: Double, bias: Double
    /// 同一层里有要多重采样的东西时，一个像素里的 4 个采样点可能分属矩形和过渡带，各算各的
    let isMultisampled: Bool
    private let isStroke: Bool

    /// `isStroke`：这块矩形其实是一条描边的直线
    init(_ rect: DeviceRect, isMultisampled: Bool = false, isStroke: Bool = false) {
        // GPU 先把顶点吸到 1/256 像素上再光栅化
        func snapped(_ v: Double) -> Double { (v * 256).rounded() / 256 }
        (left, top, right, bottom) = (snapped(rect.x), snapped(rect.y), snapped(rect.right), snapped(rect.bottom))
        // 比一个像素还窄的矩形，整体按宽度变淡
        scale = min(rect.width, rect.height, 1)
        bias = 1 - 0.5 * scale
        (self.isMultisampled, self.isStroke) = (isMultisampled, isStroke)
    }

    /// 覆盖率可能不为 0 的像素
    var area: PixelRect {
        // 不足一个像素的矩形淡边铺得更宽；多重采样时过渡带上的采样点也会带出一圈
        let margin = isMultisampled || scale < 1 ? 1 : 0
        return PixelRect(left: Int(left.rounded(.down)) - margin, top: Int(top.rounded(.down)) - margin, right: Int(right.rounded(.up)) + margin, bottom: Int(bottom.rounded(.up)) + margin)
    }

    /// 完全盖住的像素
    var solid: PixelRect {
        guard scale == 1 else { return PixelRect(x: 0, y: 0, width: 0, height: 0) }
        return PixelRect(left: Int(left.rounded(.up)), top: Int(top.rounded(.up)), right: Int(right.rounded(.down)), bottom: Int(bottom.rounded(.down)))
    }

    /// 离左右两边都够远、同一行里取值不再变的列
    var core: Range<Int> {
        let first = Int(left.rounded(.up)) + 2, end = Int(right.rounded(.down)) - 2
        return first..<max(first, end)
    }

    /// `core` 里的列在这一行上共同的取值，`u` 是第一列的；多重采样时 4 个采样点不一样就返回 nil
    func coreSample(row y: Int) -> Sample? {
        let center = SIMD2(Double(core.lowerBound) + 0.5, Double(y) + 0.5)
        guard isMultisampled else { return sample(at: center, center: center) }
        var common: Sample?
        for offset in SmoothRect.offsets {
            let value = sample(at: center + SIMD2(0, offset.y), center: center)
            if let common, common != value { return nil }
            common = value
        }
        return common
    }

    /// 4 个采样点相对像素中心的位置
    private static let offsets: [SIMD2<Double>] = [SIMD2(-0.125, -0.375), SIMD2(0.375, -0.125), SIMD2(-0.375, 0.125), SIMD2(0.125, 0.375)]

    /// 在一个像素上依次画几个矩形，`blend` 把一个采样点的取值盖到已有颜色上。
    /// 多重采样时 4 个采样点各自混合、各自存成 8 位，全画完才取平均
    @inline(__always)
    static func shade(_ rects: some Collection<SmoothRect>, _ x: Int, _ y: Int, over below: UInt32, _ blend: (Sample, UInt32) -> UInt32) -> UInt32 {
        let center = SIMD2(Double(x) + 0.5, Double(y) + 0.5)
        func color(at point: SIMD2<Double>) -> UInt32 {
            rects.reduce(below) { blend($1.sample(at: point, center: center), $0) }
        }
        guard rects.contains(where: \.isMultisampled) else { return color(at: center) }
        return PixelBlending.resolve(color(at: center + offsets[0]), color(at: center + offsets[1]), color(at: center + offsets[2]), color(at: center + offsets[3]))
    }

    /// `point` 只决定落在哪一块上（矩形、边上的带、角上的带），数值一律在像素中心求。
    /// 正好压在线上的点照 GPU 的规矩归右边、下边那一块
    private func sample(at point: SIMD2<Double>, center: SIMD2<Double>) -> Sample {
        let isLeft = point.x < left, isRight = point.x >= right, isAbove = point.y < top, isBelow = point.y >= bottom
        // 正数在外面
        var outside = SIMD2(max(left - center.x, center.x - right), max(top - center.y, center.y - bottom))
        // 直线的带另有一份从 0 算起的距离，像素中心在矩形里面时停在 0
        if isStroke, isLeft || isRight || isAbove || isBelow { outside = pointwiseMax(outside, .zero) }
        let distance: Double
        switch (isLeft || isRight, isAbove || isBelow) {
        case (false, false): distance = max(outside.x, outside.y)
        case (true, false): distance = outside.x + max(outside.y, 0)
        case (false, true): distance = outside.y + max(outside.x, 0)
        case (true, true):
            // 角外面的等距线是八边形，不是圆
            let x = isLeft ? left - point.x : point.x - right, y = isAbove ? top - point.y : point.y - bottom
            let isBesideX = isRight ? x >= y : x > y
            distance = isBesideX ? outside.x + 0.41421356 * outside.y : outside.y + 0.41421356 * outside.x
        }
        return Sample(coverage: max(0, min(1, scale * (bias - distance))),
                      u: isLeft ? 0 : isRight ? right - left : center.x - left,
                      v: isAbove ? 0 : isBelow ? bottom - top : center.y - top)
    }
}
