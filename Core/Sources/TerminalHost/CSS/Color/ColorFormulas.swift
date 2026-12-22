import Foundation

/// 各种颜色模型之间的换算公式（见 CSS Color 4）。
/// 一律单精度，运算次序照 Chromium 的写法：舍入误差一样，最后才会落到同一个 8 位色阶上。
enum ColorFormulas {
    // MARK: sRGB 那一类：曲线 + 基色矩阵

    /// 线性分量乘上 `toXYZ` 就是 CIE XYZ（D50 白点）
    struct Primaries {
        let curve: TransferFunction
        let toXYZ: ColorMatrix

        func decode(_ rgb: SIMD3<Float>) -> SIMD3<Float> { toXYZ(rgb.map { curve($0) }) }

        func encode(_ xyz: SIMD3<Float>) -> SIMD3<Float> {
            let inverseCurve = curve.inverse
            return toXYZ.inverse(xyz).map { inverseCurve($0) }
        }
    }

    // sRGB 和 Adobe RGB 的矩阵沿用 ICC 配置文件里的 16.16 定点数
    static let sRGBMatrix = ColorMatrix(SIMD3(0x6FA2, 0x6299, 0x24A0) / 65536, SIMD3(0x38F5, 0xB785, 0x0F84) / 65536, SIMD3(0x0390, 0x18DA, 0xB6CF) / 65536)
    static let a98Matrix = ColorMatrix(SIMD3(0x9C18, 0x348D, 0x2631) / 65536, SIMD3(0x4FA5, 0xA02C, 0x102F) / 65536, SIMD3(0x04FC, 0x0F95, 0xBE9C) / 65536)
    static let displayP3Matrix = ColorMatrix(
        SIMD3(0.515102, 0.291965, 0.157153), SIMD3(0.241182, 0.692236, 0.0665819), SIMD3(-0.00104941, 0.0418818, 0.784378))
    static let rec2020Matrix = ColorMatrix(
        SIMD3(0.673459, 0.165661, 0.125100), SIMD3(0.279033, 0.675338, 0.0456288), SIMD3(-0.00193139, 0.0299794, 0.797162))
    static let prophotoMatrix = ColorMatrix(
        SIMD3(0.79767007, 0.13519393, 0.031355955), SIMD3(0.28803903, 0.7118745, 8.660896e-05), SIMD3(2.4203527e-07, -1.4355471e-06, 0.82521117))
    /// D65 白点换到 D50 白点（Bradford 法）
    static let xyzD65Matrix = ColorMatrix(
        SIMD3(1.0478573, 0.022907324, -0.05016222), SIMD3(0.029570447, 0.99047565, -0.017061513), SIMD3(-0.009240473, 0.015052922, 0.75197095))
    static let xyzD50Matrix = ColorMatrix(SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1))

    // MARK: Lab

    private static let labWhite = SIMD3<Float>(0.9642, 1, 0.8251)

    static func xyz(lab: SIMD3<Float>) -> SIMD3<Float> {
        func expand(_ t: Float) -> Float { t <= 24 / 116 ? (108 / 841) * (t - 16 / 116) : t * t * t }
        let y = (lab.x + 16) / 116
        return SIMD3(expand(y + lab.y / 500), expand(y), expand(y - lab.z / 200)) * labWhite
    }

    static func lab(xyz: SIMD3<Float>) -> SIMD3<Float> {
        let limit: Float = (24 / 116) * (24 / 116) * (24 / 116)
        let t = (xyz / labWhite).map { $0 <= limit ? (841 / 108) * $0 + 16 / 116 : pow($0, 1 / 3) }
        return SIMD3(116 * t.y - 16, 500 * (t.x - t.y), 200 * (t.y - t.z))
    }

    // MARK: Oklab

    private static let lmsFromXYZD65 = ColorMatrix(
        SIMD3(0.8190224432164319, 0.3619062562801221, -0.12887378261216414),
        SIMD3(0.0329836671980271, 0.9292868468965546, 0.03614466816999844),
        SIMD3(0.048177199566046255, 0.26423952494422764, 0.6335478258136937))
    private static let lmsFromOklab = ColorMatrix(
        SIMD3(0.99999999845051981432, 0.39633779217376785678, 0.21580375806075880339),
        SIMD3(1.0000000088817607767, -0.1055613423236563494, -0.063854174771705903402),
        SIMD3(1.0000000546724109177, -0.089484182094965759684, -1.2914855378640917399))

    static func xyz(oklab: SIMD3<Float>) -> SIMD3<Float> {
        let lms = lmsFromOklab(oklab)
        return xyzD65Matrix(lmsFromXYZD65.inverse(lms * lms * lms))
    }

    static func oklab(xyz: SIMD3<Float>) -> SIMD3<Float> {
        let lms = lmsFromXYZD65(xyzD65Matrix.inverse(xyz))
        return lmsFromOklab.inverse(lms.map { $0 < 0 ? -pow(-$0, 1 / 3) : pow($0, 1 / 3) })
    }

    // MARK: 直角坐标的 a、b 和极坐标的彩度、色相

    static func polar(_ lab: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(lab.x, (lab.y * lab.y + lab.z * lab.z).squareRoot(), atan2(lab.z, lab.y) * 180 / .pi)
    }

    static func rectangular(_ lch: SIMD3<Float>) -> SIMD3<Float> {
        let hue = lch.z * .pi / 180
        return SIMD3(lch.x, lch.y * cos(hue), lch.y * sin(hue))
    }

    /// 转到 0° 到 360° 之间
    static func normalizedHue<Number: BinaryFloatingPoint>(_ degrees: Number) -> Number {
        (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }

    // MARK: HSL、HWB

    static func rgb(hsl: SIMD3<Float>) -> SIMD3<Float> {
        let (hue, saturation, lightness) = (hsl.x, hsl.y, hsl.z)
        if saturation == 0 { return SIMD3(repeating: lightness) }
        let amplitude = saturation * min(lightness, 1 - lightness)
        func channel(_ offset: Float) -> Float {
            let k = (offset + hue / 30).truncatingRemainder(dividingBy: 12)
            return lightness - amplitude * max(-1, min(k - 3, 9 - k, 1))
        }
        return SIMD3(channel(0), channel(8), channel(4))
    }

    static func hsl(rgb: SIMD3<Float>) -> SIMD3<Float> {
        let (low, high) = (rgb.min(), rgb.max())
        let lightness = (low + high) / 2
        var hue = self.hue(rgb), saturation: Float = 0
        if low != high, lightness != 0, lightness != 1 { saturation = (high - lightness) / min(lightness, 1 - lightness) }
        // 远在 sRGB 之外的颜色会算出负的饱和度，等于转半圈的正饱和度
        if saturation < 0 { (hue, saturation) = (hue + 180, -saturation) }
        return SIMD3(hue >= 360 ? hue - 360 : hue, saturation, lightness)
    }

    static func rgb(hwb: SIMD3<Float>) -> SIMD3<Float> {
        let (white, black) = (hwb.y, hwb.z)
        if white + black >= 1 { return SIMD3(repeating: white / (white + black)) }
        return rgb(hsl: SIMD3(hwb.x, 1, 0.5)).map { $0 + (white - (white + black) * $0) }
    }

    static func hwb(rgb: SIMD3<Float>) -> SIMD3<Float> {
        let hue = self.hue(rgb)
        return SIMD3(hue >= 360 ? hue - 360 : hue, rgb.min(), 1 - rgb.max())
    }

    private static func hue(_ rgb: SIMD3<Float>) -> Float {
        let (r, g, b, high) = (rgb.x, rgb.y, rgb.z, rgb.max())
        let range = high - rgb.min()
        if range == 0 { return 0 }
        if high == r { return ((g - b) / range + (g < b ? 6 : 0)) * 60 }
        return (high == g ? (b - r) / range + 2 : (r - g) / range + 4) * 60
    }
}

extension SIMD3 where Scalar == Float {
    func map(_ transform: (Float) -> Float) -> SIMD3<Float> { SIMD3(transform(x), transform(y), transform(z)) }
}
