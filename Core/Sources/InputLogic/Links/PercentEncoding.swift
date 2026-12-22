/// WHATWG URL 标准里的百分号编码
enum PercentEncoding {
    enum Component { case userinfo, path, query, fragment }

    static func encode(_ scalars: some Sequence<Unicode.Scalar>, _ component: Component) -> String {
        var out = ""
        for scalar in scalars {
            if needsEncoding(scalar, in: component) {
                for byte in String(scalar).utf8 { out += encoded(byte) }
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    static func encoded(_ byte: UInt8) -> String {
        let hex = String(byte, radix: 16, uppercase: true)
        return byte < 0x10 ? "%0" + hex : "%" + hex
    }

    /// 后面不跟两位十六进制数的百分号原样留下
    static func decode(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "%"), index + 2 < bytes.count,
               let high = hexValue(bytes[index + 1]), let low = hexValue(bytes[index + 2]) {
                out.append(high << 4 | low)
                index += 3
            } else {
                out.append(bytes[index])
                index += 1
            }
        }
        return out
    }

    static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return byte - UInt8(ascii: "A") + 10
        default: return nil
        }
    }

    private static func needsEncoding(_ scalar: Unicode.Scalar, in component: Component) -> Bool {
        if scalar.value <= 0x20 || scalar.value >= 0x7F { return true }
        switch (component, scalar) {
        case (_, "\""), (_, "<"), (_, ">"): return true
        case (.fragment, "`"): return true
        case (.query, "#"), (.query, "'"): return true
        case (.path, "#"), (.path, "?"), (.path, "^"), (.path, "`"), (.path, "{"), (.path, "}"): return true
        case (.userinfo, "#"), (.userinfo, "?"), (.userinfo, "^"), (.userinfo, "`"), (.userinfo, "{"), (.userinfo, "}"),
             (.userinfo, "/"), (.userinfo, ":"), (.userinfo, ";"), (.userinfo, "="), (.userinfo, "@"),
             (.userinfo, "["), (.userinfo, "\\"), (.userinfo, "]"), (.userinfo, "|"): return true
        default: return false
        }
    }
}
