/// 8 位三通道颜色
struct RGBColor: Equatable {
    var red: Int
    var green: Int
    var blue: Int
}

/// 解析 X11 颜色写法（XParseColor）：`rgb:r/g/b`（每段 1–4 位十六进制，位数要一致）和
/// `#rgb`、`#rrggbb`、`#rrrgggbbb`、`#rrrrggggbbbb`。颜色名不支持。
func parseColor(_ data: String) -> RGBColor? {
    let low = data.lowercased()
    if low.hasPrefix("rgb:") {
        let parts = low.dropFirst(4).utf8.split(separator: 0x2F, omittingEmptySubsequences: false)
        guard parts.count == 3, (1...4).contains(parts[0].count), parts.allSatisfy({ $0.count == parts[0].count })
        else { return nil }
        let base = Double(1 << (4 * parts[0].count) - 1)
        let channels = parts.compactMap(parseHex)
        guard channels.count == 3 else { return nil }
        let scaled = channels.map { Int((Double($0) / base * 255).rounded()) }
        return RGBColor(red: scaled[0], green: scaled[1], blue: scaled[2])
    }
    if low.hasPrefix("#") {
        let digits = Array(low.utf8.dropFirst())
        guard [3, 6, 9, 12].contains(digits.count) else { return nil }
        let width = digits.count / 3
        let channels = (0..<3).compactMap { parseHex(digits[($0 * width)..<(($0 + 1) * width)]) }
        guard channels.count == 3 else { return nil }
        // 一律取高 8 位；只有一位时补 0
        let scaled = channels.map { width == 1 ? $0 << 4 : $0 >> (4 * (width - 2)) }
        return RGBColor(red: scaled[0], green: scaled[1], blue: scaled[2])
    }
    return nil
}

private func parseHex<Digits: Collection>(_ digits: Digits) -> Int? where Digits.Element == UInt8 {
    var value = 0
    for digit in digits {
        switch digit {
        case 0x30...0x39: value = value << 4 | Int(digit - 0x30)
        case 0x61...0x66: value = value << 4 | Int(digit - 0x61 + 10)
        default: return nil
        }
    }
    return value
}
