import Basics

/// 算到底的颜色：某个颜色空间里的三个分量，加上不透明度
struct AbsoluteColor {
    var space: CSSColorSpace
    /// hsl()、hwb() 的百分数存成 0…1
    var values: SIMD3<Float>
    /// 哪几个分量缺失（写成 `none`，或者灰色的色相）：换算和显示时当 0，混色时由另一个颜色补上
    var missing: Set<Int> = []
    var alpha: Float
    var isAlphaMissing = false

    /// `rgb` 是 0xRRGGBB
    init(rgb: UInt32, alpha: UInt32 = 255) {
        self.init(space: .rgb, values: SIMD3(Float(rgb >> 16 & 0xFF), Float(rgb >> 8 & 0xFF), Float(rgb & 0xFF)), alpha: Float(alpha) / 255)
    }

    /// 限制到各颜色空间允许的范围。`nil` 表示缺失
    init(_ space: CSSColorSpace, _ channels: [Float?], alpha: Float?) {
        let values = channels.map { $0.map { $0.isNaN ? 0 : $0 } }
        self.init(space: space, values: SIMD3(values[0] ?? 0, values[1] ?? 0, values[2] ?? 0), alpha: alpha.map { $0 > 0 ? min($0, 1) : 0 } ?? 0)
        missing = Set(channels.indices.filter { channels[$0] == nil })
        isAlphaMissing = alpha == nil
        switch space {
        case .lab, .lch: self.values.x = min(100, max(0, self.values.x))
        case .oklab, .oklch: self.values.x = min(1, max(0, self.values.x))
        default: break
        }
        if space.hueIndex == 2 { self.values.y = max(0, self.values.y) }
    }

    /// 颜色函数里写的数（百分比已经按 `percentReferences` 换算过）。
    /// `isClamped`：直接写出来的颜色超出范围要截住，由别的颜色推算出来的不截；`isLegacySyntax`：逗号分隔的老写法
    init(_ space: CSSColorSpace, written channels: [Double?], alpha: Double?, isClamped: Bool, isLegacySyntax: Bool = false) {
        var channels = channels, alpha = alpha
        for index in channels.indices {
            guard var value = channels[index] else { continue }
            if index == space.hueIndex {
                value = value.isFinite ? ColorFormulas.normalizedHue(value) : 0
            } else if space == .rgb {
                if isClamped || !value.isFinite { value = value > 0 ? min(value, 255) : 0 }
            } else if space.isLegacy {
                value /= 100
                if isClamped { value = max(0, isLegacySyntax ? min(value, 1) : value) }
            }
            channels[index] = value
        }
        // 老写法的不透明度历来按 8 位存
        if space == .rgb, isLegacySyntax { alpha = alpha.map { ($0 * 255).rounded() / 255 } }
        self.init(space, channels.map { $0.map(Float.init) }, alpha: alpha.map(Float.init))
    }

    init(space: CSSColorSpace, values: SIMD3<Float>, missing: Set<Int> = [], alpha: Float, isAlphaMissing: Bool = false) {
        (self.space, self.values, self.missing, self.alpha, self.isAlphaMissing) = (space, values, missing, alpha, isAlphaMissing)
    }

    static let black = AbsoluteColor(rgb: 0x000000)
    static let white = AbsoluteColor(rgb: 0xFFFFFF)
}

// MARK: 显示

extension AbsoluteColor {
    /// 画到屏幕上的颜色：超出 sRGB 的部分截掉，每个通道四舍五入到 8 位
    var rgba: RGBA {
        // 乘 255 要用双精度：0.7 存成单精度略小于 0.7，画出来是 178 而不是 179
        func byte(_ value: Float) -> UInt8 { value > 0 ? UInt8(Double(min(value, 1)) * 255 + 0.5) : 0 }
        let channels = sRGB
        return RGBA(byte(channels.x), byte(channels.y), byte(channels.z), Double(alpha))
    }

    /// getComputedStyle 写成 "rgb(r, g, b)" / "rgba(…)" 时的三个数；它写成 color(…)、lab(…) 的颜色为 nil
    var serializedRGB: SIMD3<UInt8>? {
        guard space.isLegacy else { return nil }
        // 加上一点点：正好落在 .5 的（如 hsl(0 0% 50%)）不要因为误差舍下去
        let channels = space == .rgb ? values : (sRGB + 1e-7) * 255
        return SIMD3<UInt8>(channels.map { $0 > 0 ? min($0, 255).rounded() : 0 })
    }

    /// contrast-color()：黑白两色里和它对比度更高的一个
    var contrasting: AbsoluteColor {
        let color = rgba
        func light(_ byte: UInt8) -> Float { TransferFunction.sRGB(Float(byte) / 255) }
        let luminance = 0.2126 * light(color.r) + 0.7152 * light(color.g) + 0.0722 * light(color.b) + 0.05
        return luminance / 0.05 > 1.05 / luminance ? .black : .white
    }
}

// MARK: 换算

extension AbsoluteColor {
    /// 彩度低于它就算灰色，色相没有意义
    private static let achromaticChroma: Float = 0.02

    func converted(to target: CSSColorSpace) -> AbsoluteColor {
        if target == space { return self }
        var source = self
        for index in missing { source.values[index] = 0 }

        var result = AbsoluteColor(space: target, values: values, alpha: alpha, isAlphaMissing: isAlphaMissing)
        switch target {
        case .srgb: result.values = source.sRGB
        case .rgb: result.values = source.sRGB * 255
        case .hsl:
            result.values = ColorFormulas.hsl(rgb: source.sRGB)
            if result.values.y == 0 { result.missing = [0] }
        case .hwb:
            result.values = ColorFormulas.hwb(rgb: source.sRGB)
            if result.values.y + result.values.z >= 1 { result.missing = [0] }
        case .lab: result.values = source.lab
        case .oklab: result.values = source.oklab
        case .lch, .oklch:
            result.values = ColorFormulas.polar(target == .lch ? source.lab : source.oklab)
            // oklab() 直接换到 oklch 时色相可能是负的，Chromium 只在这条路上漏了转正
            if target == .lch || space != .oklab { result.values.z = ColorFormulas.normalizedHue(result.values.z) }
            if result.values.y <= AbsoluteColor.achromaticChroma { result.missing = [2] }
        default: result.values = target.primaries!.encode(source.xyz)
        }
        return result
    }

    /// sRGB 分量，以 1 为满；宽色域的颜色会超出 0…1
    var sRGB: SIMD3<Float> {
        switch space {
        case .srgb: return values
        case .rgb: return values / 255
        case .hsl: return ColorFormulas.rgb(hsl: values)
        case .hwb: return ColorFormulas.rgb(hwb: values)
        default: return CSSColorSpace.srgb.primaries!.encode(xyz)
        }
    }

    private var xyz: SIMD3<Float> {
        switch space {
        case .rgb, .hsl, .hwb: return CSSColorSpace.srgb.primaries!.decode(sRGB)
        case .lab, .lch: return ColorFormulas.xyz(lab: lab)
        case .oklab, .oklch: return ColorFormulas.xyz(oklab: oklab)
        default: return space.primaries!.decode(values)
        }
    }

    private var lab: SIMD3<Float> {
        switch space {
        case .lab: return values
        case .lch: return ColorFormulas.rectangular(values)
        default: return ColorFormulas.lab(xyz: xyz)
        }
    }

    private var oklab: SIMD3<Float> {
        switch space {
        case .oklab: return values
        case .oklch: return ColorFormulas.rectangular(values)
        default: return ColorFormulas.oklab(xyz: xyz)
        }
    }
}

private extension CSSColorSpace {
    /// `color()` 能写的那些空间都有，其它为 nil
    var primaries: ColorFormulas.Primaries? {
        switch self {
        case .srgb: return ColorFormulas.Primaries(curve: .sRGB, toXYZ: ColorFormulas.sRGBMatrix)
        case .srgbLinear: return ColorFormulas.Primaries(curve: .linear, toXYZ: ColorFormulas.sRGBMatrix)
        case .displayP3: return ColorFormulas.Primaries(curve: .sRGB, toXYZ: ColorFormulas.displayP3Matrix)
        case .displayP3Linear: return ColorFormulas.Primaries(curve: .linear, toXYZ: ColorFormulas.displayP3Matrix)
        case .a98RGB: return ColorFormulas.Primaries(curve: .a98, toXYZ: ColorFormulas.a98Matrix)
        case .prophotoRGB: return ColorFormulas.Primaries(curve: .prophoto, toXYZ: ColorFormulas.prophotoMatrix)
        case .rec2020: return ColorFormulas.Primaries(curve: .rec2020, toXYZ: ColorFormulas.rec2020Matrix)
        case .xyzD50: return ColorFormulas.Primaries(curve: .linear, toXYZ: ColorFormulas.xyzD50Matrix)
        case .xyzD65: return ColorFormulas.Primaries(curve: .linear, toXYZ: ColorFormulas.xyzD65Matrix)
        case .rgb, .hsl, .hwb, .lab, .lch, .oklab, .oklch: return nil
        }
    }
}
