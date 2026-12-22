import Foundation

/// 配置项的校验在原版里是一串 JS 字符串操作，边角（哪些算空白、`parseFloat` 吃到哪为止、
/// 数字怎么变回字符串）会决定一项写法"算不算数"，所以照 ECMAScript 的规则重做，不用 Foundation 的。
enum JSText {
    /// `String.prototype.trim`
    static func trim(_ text: String) -> String {
        let scalars = text.unicodeScalars
        guard let first = scalars.firstIndex(where: { !isWhitespace($0) }),
              let last = scalars.lastIndex(where: { !isWhitespace($0) }) else { return "" }
        return String(scalars[first...last])
    }

    /// ECMAScript 的 WhiteSpace + LineTerminator。比 CSS 的空白多出 U+00A0、U+FEFF 这些。
    static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: return true
        default: return false
        }
    }

    /// 全局函数 `parseFloat`：跳过前导空白，取能构成十进制数的最长前缀；一个数字都没有就是 NaN。
    static func parseFloat(_ text: String) -> Double {
        let chars = Array(text.unicodeScalars.drop(while: isWhitespace))
        var i = 0
        if i < chars.count, chars[i] == "+" || chars[i] == "-" { i += 1 }
        let infinity = Array("Infinity".unicodeScalars)
        if chars.count - i >= infinity.count, Array(chars[i..<i + infinity.count]) == infinity {
            return chars[0] == "-" ? -.infinity : .infinity
        }
        func skipDigits() -> Int {
            let start = i
            while i < chars.count, isDigit(chars[i]) { i += 1 }
            return i - start
        }
        var digits = skipDigits()
        if i < chars.count, chars[i] == "." {
            i += 1
            digits += skipDigits()
        }
        guard digits > 0 else { return .nan }
        if i < chars.count, chars[i] == "e" || chars[i] == "E" {
            let mantissaEnd = i
            i += 1
            if i < chars.count, chars[i] == "+" || chars[i] == "-" { i += 1 }
            if skipDigits() == 0 { i = mantissaEnd }        // "2em" 里的 e 不是指数
        }
        return decimal(chars[0..<i])
    }

    /// `String(number)`（Number::toString，十进制）
    static func string(from number: Double) -> String {
        if number.isNaN { return "NaN" }
        if number.isInfinite { return number < 0 ? "-Infinity" : "Infinity" }
        if number == 0 { return "0" }
        if number < 0 { return "-" + string(from: -number) }
        // Swift 的 description 给出的是同一组最短数字，只是排版规则不同：拆出数字和指数后按 JS 的规则重排
        let (digits, exponent) = shortestDigits(number)
        let k = digits.count, n = exponent                  // 数值 = 0.d1d2…dk × 10^n
        if k <= n, n <= 21 { return digits + String(repeating: "0", count: n - k) }
        if 0 < n, n <= 21 { return digits.prefix(n) + "." + digits.dropFirst(n) }
        if -6 < n, n <= 0 { return "0." + String(repeating: "0", count: -n) + digits }
        let e = n - 1
        let mantissa = k == 1 ? digits : digits.prefix(1) + "." + digits.dropFirst(1)
        return mantissa + "e" + (e < 0 ? "-" : "+") + String(abs(e))
    }

    static func isDigit(_ scalar: Unicode.Scalar) -> Bool { scalar.value &- 0x30 < 10 }

    /// 把一段已经确认是十进制数写法的字符转成数：四舍五入到最近的 Double，溢出得到 ±Infinity，不受系统小数点设置影响。
    static func decimal<S: Sequence>(_ scalars: S) -> Double where S.Element == Unicode.Scalar {
        var text = String.UnicodeScalarView()
        text.append(contentsOf: scalars)
        return Double(String(text)) ?? .nan
    }

    private static func shortestDigits(_ number: Double) -> (digits: String, exponent: Int) {
        let text = number.description
        let parts = text.split(separator: "e")
        var exponent = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        let mantissa = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        let whole = String(mantissa[0])
        let fraction = mantissa.count > 1 ? String(mantissa[1]) : ""
        var digits = whole + fraction
        exponent += whole.count
        let leadingZeros = digits.prefix { $0 == "0" }.count
        digits.removeFirst(leadingZeros)
        exponent -= leadingZeros
        while digits.last == "0" { digits.removeLast() }
        return (digits, exponent)
    }
}
