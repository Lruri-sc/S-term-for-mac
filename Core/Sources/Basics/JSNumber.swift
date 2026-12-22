import Foundation

/// 原版把很多坐标先 `toFixed` 成字符串写进 CSS，再由浏览器解析回来。这一步的舍入会影响最终
/// 像素，所以照 JS 的规则实现，不能用 printf（遇到恰好一半时两边取的方向不同）。
public enum JSNumber {
    /// 等价于 `Number(value.toFixed(digits))`。digits 取 0...6。
    /// 每帧要算上万次，所以直接在数上舍入，不真的拼字符串
    public static func rounded(_ value: Double, _ digits: Int) -> Double {
        guard value.isFinite, abs(value) < 1e21 else { return value }
        let scale = powers[digits], magnitude = abs(value), product = magnitude * scale
        // 大到这个程度，乘完已经没有小数部分可看
        guard product < 1e15 else { return Double(toFixed(value, digits)) ?? value }
        let whole = product.rounded(.down), fraction = product - whole
        // 乘法自己也有舍入：刚好落在一半上时，要看真正的值在哪一边
        let isUp = fraction > 0.5 || (fraction == 0.5 && (-product).addingProduct(magnitude, scale) >= 0)
        let result = (isUp ? whole + 1 : whole) / scale
        return value < 0 ? -result : result
    }

    private static let powers: [Double] = [1, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6]

    /// 等价于 JS 的 `value.toFixed(digits)`：按 value 的精确二进制值取最近的十进制，恰好一半时取大的那个。
    public static func toFixed(_ value: Double, _ digits: Int) -> String {
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
        if value < 0 {
            let s = toFixed(-value, digits)
            return "-" + s                      // JS 对 (-0.001).toFixed(2) 给 "-0.00"，照搬
        }
        // printf 的 %.{n}f 也是按精确值舍入，只有恰好一半时用"取偶"。先判断是不是恰好一半。
        let scale = pow(10.0, Double(digits))
        let scaled = value * scale
        let floorValue = scaled.rounded(.down)
        if value < 9e15 / scale, scaled - floorValue == 0.5, (floorValue + 0.5) / scale == value, isExactHalf(value, scale: scale, floorValue: floorValue) {
            return String(format: "%.\(digits)f", (floorValue + 1) / scale)
        }
        return String(format: "%.\(digits)f", value)
    }

    /// value * scale 是否精确等于 floorValue + 0.5（用 fma 查乘法有没有舍入误差）
    private static func isExactHalf(_ value: Double, scale: Double, floorValue: Double) -> Bool {
        let product = value * scale
        return (-product).addingProduct(value, scale) == 0 && product == floorValue + 0.5
    }
}
