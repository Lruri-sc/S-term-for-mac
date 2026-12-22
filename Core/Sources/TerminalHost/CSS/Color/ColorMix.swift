/// 混色时色相沿哪边走
enum HuePath: String {
    case shorter, longer, increasing, decreasing
}

extension AbsoluteColor {
    /// 换到 `space` 里混合，`amount` 是第二个颜色占的份额
    static func mix(_ first: AbsoluteColor, _ second: AbsoluteColor, in space: CSSColorSpace, along path: HuePath, amount: Float) -> AbsoluteColor {
        var (a, b) = (first.convertedForMixing(to: space), second.convertedForMixing(to: space))
        a.fillMissing(from: b)
        b.fillMissing(from: a)

        // 除了色相，分量都要先乘上不透明度再混，混完再除回去
        let channels: [Float?] = (0..<3).map { index in
            if a.missing.contains(index), b.missing.contains(index) { return nil }
            if index == space.hueIndex { return mixHue(a.values[index], b.values[index], along: path, amount) }
            return blend(a.values[index] * a.premultiplier, b.values[index] * b.premultiplier, amount)
        }
        var result = AbsoluteColor(space, channels, alpha: a.isAlphaMissing && b.isAlphaMissing ? nil : blend(a.alpha, b.alpha, amount))
        if result.premultiplier != 0 {
            for index in 0..<3 where index != space.hueIndex { result.values[index] /= result.premultiplier }
        }
        return result
    }

    /// 不透明度缺失时，按没有乘过算
    private var premultiplier: Float { isAlphaMissing ? 1 : alpha }

    private static func blend(_ from: Float, _ to: Float, _ amount: Float) -> Float {
        Float(Double(from) + Double(to - from) * Double(amount))
    }

    private static func mixHue(_ from: Float, _ to: Float, along path: HuePath, _ amount: Float) -> Float {
        var (from, to) = (from, to)
        let difference = to - from
        switch path {
        case .shorter:
            if difference > 180 { from += 360 } else if difference < -180 { to += 360 }
        case .longer:
            if difference > 0, difference < 180 { from += 360 } else if difference > -180, difference <= 0 { to += 360 }
        case .increasing:
            if difference < 0 { to += 360 }
        case .decreasing:
            if difference > 0 { from += 360 }
        }
        return ColorFormulas.normalizedHue(blend(from, to, amount))
    }

    // MARK: 缺失的分量

    private mutating func fillMissing(from other: AbsoluteColor) {
        for index in missing where !other.missing.contains(index) {
            values[index] = other.values[index]
            missing.remove(index)
        }
        if isAlphaMissing, !other.isAlphaMissing { (alpha, isAlphaMissing) = (other.alpha, false) }
    }

    /// 换颜色空间时，两边意思相同的分量（色相对色相、亮度对亮度）要是缺失的，换完还算缺失
    private func convertedForMixing(to target: CSSColorSpace) -> AbsoluteColor {
        var result = converted(to: target)
        if target != space {
            for index in missing {
                guard let carried = space.analogousIndex(of: index, in: target) else { continue }
                result.missing.insert(carried)
            }
        }
        return result
    }
}

private extension CSSColorSpace {
    enum Family { case rgb, lab, lch, hsl, hwb }

    var family: Family {
        switch self {
        case .lab, .oklab: return .lab
        case .lch, .oklch: return .lch
        case .hsl: return .hsl
        case .hwb: return .hwb
        default: return .rgb
        }
    }

    /// 第 `index` 个分量在另一个颜色空间里对应第几个；没有对应的为 nil
    func analogousIndex(of index: Int, in other: CSSColorSpace) -> Int? {
        switch (family, other.family) {
        case let (a, b) where a == b: return index
        case (.lab, .lch), (.lch, .lab), (.hsl, .hwb), (.hwb, .hsl): return index == 0 ? 0 : nil
        case (.lch, .hsl), (.hsl, .lch): return 2 - index
        case (.lab, .hsl), (.hwb, .lch): return index == 0 ? 2 : nil
        case (.hsl, .lab): return index == 2 ? 0 : nil
        default: return nil
        }
    }
}
