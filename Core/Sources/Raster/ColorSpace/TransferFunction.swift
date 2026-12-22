import Foundation

/// 编码值与线性光之间的换算：x < d 时是 cx + f，否则是 (ax + b)^g + e。
///
/// 移植自 skcms（Skia 的色彩库）。原版浏览器内核用它把颜色换到显示器的色彩空间，
/// 连对数和指数都是同一套近似算法，这里照搬，换出来的每个色阶才会一样。
struct TransferFunction: Hashable {
    var g: Float, a: Float, b: Float, c: Float, d: Float, e: Float, f: Float

    static let sRGB = TransferFunction(g: 2.4, a: Float(1 / 1.055), b: Float(0.055 / 1.055), c: Float(1 / 12.92), d: 0.04045, e: 0, f: 0)

    var isValid: Bool {
        (a + b + c + d + e + f + g).isFinite && a >= 0 && c >= 0 && d >= 0 && g >= 0 && a * d + b >= 0
    }

    func isClose(to other: TransferFunction) -> Bool {
        [g - other.g, a - other.a, b - other.b, c - other.c, d - other.d, e - other.e, f - other.f].allSatisfy { abs($0) < 0.001 }
    }

    func callAsFunction(_ value: Float) -> Float {
        let sign: Float = value < 0 ? -1 : 1
        let x = value * sign
        return sign * (x < d ? c * x + f : fastPower(a * x + b, g) + e)
    }

    /// 反函数。两段在 d 处接不上、或者参数不成立时没有。
    func inverted() -> TransferFunction? {
        guard isValid else { return nil }
        let linearEnd = c * d + f
        let curveStart = fastPower(a * d + b, g) + e
        guard abs(linearEnd - curveStart) <= 1 / 512 else { return nil }
        var inverse = TransferFunction(g: 0, a: 0, b: 0, c: 0, d: linearEnd, e: 0, f: 0)
        if inverse.d > 0 {
            inverse.c = 1 / c
            inverse.f = -f / c
        }
        let k = fastPower(a, -g)
        inverse.g = 1 / g
        inverse.a = k
        inverse.b = -k * e
        inverse.e = -b / a
        guard inverse.a >= 0 else { return nil }
        if inverse.a * inverse.d + inverse.b < 0 { inverse.b = -inverse.a * inverse.d }
        guard inverse.isValid else { return nil }
        // 保证 1 换过去再换回来还是 1
        var one = self(1)
        guard one.isFinite else { return nil }
        let sign: Float = one < 0 ? -1 : 1
        one *= sign
        if one < inverse.d {
            inverse.f = 1 - sign * inverse.c * one
        } else {
            inverse.e = 1 - sign * fastPower(inverse.a * one + inverse.b, inverse.g)
        }
        return inverse.isValid ? inverse : nil
    }
}

func fastLog2(_ x: Float) -> Float {
    let bits = Int32(bitPattern: x.bitPattern)
    let exponent = Float(bits) * (1 / Float(1 << 23))
    let mantissa = Float(bitPattern: UInt32(bitPattern: (bits & 0x007F_FFFF) | 0x3F00_0000))
    return exponent - 124.225514990 - 1.498030302 * mantissa - 1.725879990 / (0.3520887068 + mantissa)
}

func fastLog(_ x: Float) -> Float { 0.69314718 * fastLog2(x) }

func fastExp2(_ x: Float) -> Float {
    if x > 128 { return .infinity }
    if x < -127 { return 0 }
    let fraction = x - x.rounded(.down)
    let bits = Float(1 << 23) * (x + 121.274057500 - 1.490129070 * fraction + 27.728023300 / (4.84252568 - fraction))
    if bits >= Float(Int32.max) { return .infinity }
    if bits < 0 { return 0 }
    return Float(bitPattern: UInt32(Int32(bits)))
}

func fastPower(_ x: Float, _ y: Float) -> Float {
    if x <= 0 { return 0 }
    if x == 1 { return 1 }
    return fastExp2(fastLog2(x) * y)
}
