import Foundation

/// 颜色分量和光强之间的换算曲线，参数的意思和 ICC 的一样：
/// x > d 时是 (a·x + b)^g + e，否则是 c·x + f；负数按原点对称
struct TransferFunction {
    var g: Float, a: Float, b: Float, c: Float, d: Float, e: Float, f: Float

    static let linear = TransferFunction(g: 1, a: 1, b: 0, c: 0, d: 0, e: 0, f: 0)
    static let sRGB = TransferFunction(g: 2.4, a: Float(1 / 1.055 as Double), b: Float(0.055 / 1.055 as Double), c: Float(1 / 12.92 as Double), d: 0.04045, e: 0, f: 0)
    static let a98 = TransferFunction(g: 2.2, a: 1, b: 0, c: 0, d: 0, e: 0, f: 0)
    static let prophoto = TransferFunction(g: 1.8, a: 1, b: 0, c: 0, d: 0, e: 0, f: 0)
    static let rec2020 = TransferFunction(g: 2.22222, a: 0.909672, b: 0.0903276, c: 0.222222, d: 0.0812429, e: 0, f: 0)

    func callAsFunction(_ x: Float) -> Float {
        let magnitude = abs(x)
        let value: Float
        if magnitude <= d {
            value = c * magnitude + f
        } else {
            let base = max(a * magnitude + b, 0)
            value = (g == 1 ? base : pow(base, g)) + e
        }
        return x < 0 ? -value : value
    }

    var inverse: TransferFunction {
        var inverse = TransferFunction(g: 1 / g, a: pow(a, -g), b: 0, c: 0, d: c * d + f, e: -b / a, f: 0)
        if inverse.d > 0 { (inverse.c, inverse.f) = (1 / c, -f / c) }
        inverse.b = max(-inverse.a * e, -inverse.a * inverse.d)
        // 舍入误差之下也要保证 1 换过去再换回来还是 1
        let one = self(1)
        if one < inverse.d { inverse.f = 1 - inverse.c * one } else { inverse.e = 1 - pow(inverse.a * one + inverse.b, inverse.g) }
        return inverse
    }
}
