import Foundation

/// 式子里的运算。规则（尤其是 0、±∞、NaN 的去向）照 css-values-4 和 Blink 的实现。
enum CSSMathOperator {
    case add, subtract, multiply, invert
    case min, max, clamp
    case roundNearest, roundUp, roundDown, roundToZero, mod, rem
    /// 三角函数的参数、反三角函数的结果都是度
    case sin, cos, tan, asin, acos, atan, atan2
    case pow, sqrt, hypot, log, exp
    case abs, sign
    case progress

    func apply(_ x: [Double]) -> Double {
        if x.contains(where: \.isNaN) { return .nan }
        switch self {
        case .add: return x[0] + x[1]
        case .subtract: return x[0] - x[1]
        case .multiply: return x[0] * x[1]
        case .invert: return 1 / x[0]
        case .min: return x.dropFirst().reduce(x[0], CSSMathOperator.smaller)
        case .max: return x.dropFirst().reduce(x[0], CSSMathOperator.larger)
        case .clamp: return CSSMathOperator.larger(x[0], CSSMathOperator.smaller(x[1], x[2]))
        case .roundNearest, .roundUp, .roundDown, .roundToZero: return round(x[0], to: x[1])
        case .mod: return CSSMathOperator.modulus(x[0], x[1])
        case .rem: return x[1] == 0 || x[0].isInfinite ? .nan : fmod(x[0], x[1])
        case .sin: return CSSMathOperator.sineCosine(degrees: x[0]).sine
        case .cos: return CSSMathOperator.sineCosine(degrees: x[0]).cosine
        case .tan: return CSSMathOperator.tangent(degrees: x[0])
        case .asin: return Foundation.asin(x[0]) * CSSMathOperator.degreesPerRadian
        case .acos: return Foundation.acos(x[0]) * CSSMathOperator.degreesPerRadian
        case .atan: return Foundation.atan(x[0]) * CSSMathOperator.degreesPerRadian
        case .atan2: return Foundation.atan2(x[0], x[1]) * CSSMathOperator.degreesPerRadian
        case .pow: return Foundation.pow(x[0], x[1])
        case .sqrt: return x[0].squareRoot()
        case .hypot: return x.reduce(0, Foundation.hypot)
        case .log: return x.count == 1 ? Foundation.log(x[0]) : log2(x[0]) / log2(x[1])
        case .exp: return Foundation.exp(x[0])
        case .abs: return Swift.abs(x[0])
        case .sign: return x[0] == 0 ? x[0] : x[0] > 0 ? 1 : -1
        case .progress:
            let progress = (x[0] - x[1]) / (x[2] - x[1])
            return progress.isNaN ? progress : Swift.min(Swift.max(progress, 0), 1)
        }
    }

    static let degreesPerRadian = 180 / Double.pi

    // MARK: 比较（−0 算作比 +0 小）

    private static func smaller(_ a: Double, _ b: Double) -> Double {
        a == 0 && b == 0 ? (a.sign == .minus ? a : b) : Swift.min(a, b)
    }

    private static func larger(_ a: Double, _ b: Double) -> Double {
        a == 0 && b == 0 ? (a.sign == .minus ? b : a) : Swift.max(a, b)
    }

    // MARK: 取整

    private func round(_ value: Double, to step: Double) -> Double {
        if step == 0 || (value.isInfinite && step.isInfinite) { return .nan }
        if value.isInfinite || fmod(value, step) == 0 { return value }
        let isNegative = value < 0
        if step.isInfinite {
            // 这时只剩 0 和 ±∞ 两个"倍数"可选
            switch self {
            case .roundUp: return isNegative ? -0.0 : .infinity
            case .roundDown: return isNegative ? -.infinity : 0
            default: return isNegative ? -0.0 : 0
            }
        }
        let remainder = Swift.abs(fmod(value, step)), size = Swift.abs(step)
        let towardZero = Swift.abs(value) - remainder, awayFromZero = towardZero + size
        let picksAway: Bool
        switch self {
        case .roundUp: picksAway = !isNegative
        case .roundDown: picksAway = isNegative
        case .roundToZero: picksAway = false
        default: picksAway = isNegative ? remainder > size / 2 : remainder >= size / 2      // 正好一半时往 +∞ 走
        }
        let magnitude = picksAway ? awayFromZero : towardZero
        return isNegative ? -magnitude : magnitude
    }

    private static func modulus(_ value: Double, _ step: Double) -> Double {
        if step == 0 || value.isInfinite || (step.isInfinite && value.sign != step.sign) { return .nan }
        let remainder = fmod(value, step)
        if remainder == 0 { return step.sign == .minus ? -0.0 : 0 }
        return remainder.sign == step.sign ? remainder : remainder + step
    }

    // MARK: 三角函数（45° 的整数倍要精确）

    private static func sineCosine(degrees: Double) -> (sine: Double, cosine: Double) {
        guard let octant = octant(degrees) else { return (Foundation.sin(degrees / degreesPerRadian), Foundation.cos(degrees / degreesPerRadian)) }
        let half = 0.5.squareRoot()
        let sines = [0, half, 1, half, 0, -half, -1, -half]
        return (sines[octant], sines[(octant + 2) & 7])
    }

    private static func tangent(degrees: Double) -> Double {
        guard let octant = octant(degrees) else { return Foundation.tan(degrees / degreesPerRadian) }
        return [0, 1, .infinity, -1, 0, 1, -.infinity, -1][octant]
    }

    private static func octant(_ degrees: Double) -> Int? {
        guard Swift.abs(degrees) < 90_000_000, let count = Int(exactly: degrees / 45) else { return nil }
        return count & 7
    }
}
