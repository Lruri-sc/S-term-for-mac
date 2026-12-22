/// 解析好的 CSS 颜色。和当时的文字颜色（currentcolor）有关的，要等用的时候才算得出来。
indirect enum CSSColor {
    case absolute(AbsoluteColor)
    /// currentcolor
    case current
    /// color-mix()。`amount`：第二个颜色占的份额；`opacity`：两边的百分比加起来不足 100% 时，整体要淡多少
    case mix(CSSColor, CSSColor, space: CSSColorSpace, path: HuePath, amount: Double, opacity: Double)
    /// 相对颜色 `rgb(from …)`：把原颜色换到 `space`，各分量代进式子里。nil 是 `none`
    case relative(CSSColor, space: CSSColorSpace, channels: [CSSMathExpression?], alpha: CSSMathExpression?)
    /// `alpha(from … / …)`：只换掉不透明度
    case alpha(CSSColor, CSSMathExpression?)
    case contrast(CSSColor)

    /// 写得不对时为 nil
    static func parse(_ text: String) -> CSSColor? {
        CSSSyntax.components(of: text).flatMap(CSSColorParser.parse)
    }

    /// 用在某个属性上时是什么颜色
    func resolved(current: AbsoluteColor) -> AbsoluteColor {
        let color = value(current)
        guard color.space.isLegacy else { return color }
        // 推算出来的颜色对外一律说成 color(srgb …)，OSC 10 / 11 因此答不出具体的数
        switch self {
        case .absolute, .current, .contrast: return color
        case .alpha: return dependsOnCurrent ? color.converted(to: .srgb) : color
        case .mix, .relative: return color.converted(to: .srgb)
        }
    }

    private var dependsOnCurrent: Bool {
        switch self {
        case .absolute: return false
        case .current: return true
        case .mix(let first, let second, _, _, _, _): return first.dependsOnCurrent || second.dependsOnCurrent
        case .relative(let origin, _, _, _), .alpha(let origin, _), .contrast(let origin): return origin.dependsOnCurrent
        }
    }

    private func value(_ current: AbsoluteColor) -> AbsoluteColor {
        switch self {
        case .absolute(let color): return color
        case .current: return current
        case .contrast(let origin): return origin.value(current).contrasting
        case .mix(let first, let second, let space, let path, let amount, let opacity):
            var color = AbsoluteColor.mix(first.value(current), second.value(current), in: space, along: path, amount: Float(amount))
            color.alpha *= Float(opacity)
            return color
        case .relative(let origin, let space, let channels, let alpha):
            let color = origin.value(current).converted(to: space)
            var names = ["alpha": Double(color.alpha)]
            for (index, name) in space.channelNames.enumerated() {
                // 式子里的 s、l、w、b 按 0…100 算
                let isPercentage = space.isLegacy && space != .rgb && index > 0
                names[name] = Double(color.values[index]) * (isPercentage ? 100 : 1)
            }
            let written = zip(channels, space.percentReferences).map { CSSColor.evaluate($0, names, percentReference: $1) }
            return AbsoluteColor(space, written: written, alpha: CSSColor.evaluate(alpha, names, percentReference: 1), isClamped: false)
        case .alpha(let origin, let alpha):
            var color = origin.value(current)
            color = AbsoluteColor(
                color.space, (0..<3).map { color.values[$0] },
                alpha: CSSColor.evaluate(alpha, ["alpha": Double(color.alpha)], percentReference: 1).map(Float.init))
            // rgb() 一类的写法表达不了缺失的不透明度
            return color.isAlphaMissing && color.space.isLegacy ? color.converted(to: .srgb) : color
        }
    }

    private static func evaluate(_ expression: CSSMathExpression?, _ channels: [String: Double], percentReference: Double) -> Double? {
        guard let expression else { return nil }
        let context = CSSMathContext(resolve: { $1 == .percent ? $0 / 100 * percentReference : $0 }, channels: channels)
        let value = expression.value(in: context), limit = Double(Float.greatestFiniteMagnitude)
        return value.isNaN ? 0 : max(-limit, min(limit, value))
    }
}
