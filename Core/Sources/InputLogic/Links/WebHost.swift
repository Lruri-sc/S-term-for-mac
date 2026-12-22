import Foundation

/// WHATWG URL 标准里的主机名：域名、IPv4、方括号里的 IPv6
enum WebHost {
    /// 规范化之后的写法；无效时返回 nil
    static func serialized(_ text: some BidirectionalCollection<Unicode.Scalar>) -> String? {
        if text.first == "[" {
            guard text.count > 2, text.last == "]" else { return nil }
            return IPv6Address(String(String.UnicodeScalarView(text.dropFirst().dropLast()))).map { "[\($0.serialized)]" }
        }
        let decoded = PercentEncoding.decode(Array(String(String.UnicodeScalarView(text)).utf8))
        guard let domain = InternationalDomain.toASCII(String(decoding: decoded, as: UTF8.self)),
              !domain.isEmpty, !domain.unicodeScalars.contains(where: isForbidden) else { return nil }
        // 最后一段是数字的（"1.2.3"、"0x7f.1"、"256"）只能是 IPv4，解析不了就算无效
        return IPv4Address.isNumeric(domain) ? IPv4Address.serialized(domain) : domain
    }

    private static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value <= 0x20 || scalar.value == 0x7F { return true }
        switch scalar {
        case "#", "%", "/", ":", "<", ">", "?", "@", "[", "\\", "]", "^", "|": return true
        default: return false
        }
    }
}

/// 浏览器认的 IPv4 写法比点分十进制宽：可以少写几段，每段可以是十六进制（0x）或八进制（0 开头）
private enum IPv4Address {
    static func isNumeric(_ host: String) -> Bool {
        guard let last = parts(host).last else { return false }
        return (!last.isEmpty && last.utf8.allSatisfy { (0x30...0x39).contains($0) }) || number(last) != nil
    }

    static func serialized(_ host: String) -> String? {
        let parts = parts(host)
        guard parts.count <= 4 else { return nil }
        let numbers = parts.compactMap(number)
        guard numbers.count == parts.count, let last = numbers.last else { return nil }
        // 最后一段把省掉的几段都包了
        guard numbers.dropLast().allSatisfy({ $0 <= 0xFF }), last < 1 << (8 * (5 - numbers.count)) else { return nil }
        let address = numbers.dropLast().enumerated().reduce(last) { $0 | $1.element << (8 * (3 - $1.offset)) }
        return [24, 16, 8, 0].map { String(address >> $0 & 0xFF) }.joined(separator: ".")
    }

    /// 末尾允许多一个点
    private static func parts(_ host: String) -> [Substring] {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count > 1 && parts.last!.isEmpty ? parts.dropLast() : parts
    }

    /// 太大的数封顶，反正都会判成无效
    private static func number(_ text: Substring) -> UInt64? {
        var digits = text
        var radix: UInt64 = 10
        if digits.hasPrefix("0x") || digits.hasPrefix("0X") {
            digits = digits.dropFirst(2)
            radix = 16
        } else if digits.count >= 2, digits.hasPrefix("0") {
            digits = digits.dropFirst()
            radix = 8
        } else if digits.isEmpty {
            return nil
        }
        var value: UInt64 = 0
        for byte in digits.utf8 {
            guard let digit = PercentEncoding.hexValue(byte), digit < radix else { return nil }
            value = min(value * radix + UInt64(digit), 1 << 40)
        }
        return value
    }
}

private struct IPv6Address {
    /// 16 字节，网络字节序
    private let bytes: [UInt8]

    init?(_ text: String) {
        // inet_pton 收的是 C 字符串，先挡掉里面有 NUL 的
        guard text.utf8.allSatisfy({ PercentEncoding.hexValue($0) != nil || $0 == UInt8(ascii: ":") || $0 == UInt8(ascii: ".") }) else { return nil }
        // 末尾写成点分十进制的，inet_pton 允许每段前面补零，浏览器不允许
        if let tail = text.split(separator: ":").last, tail.contains(".") {
            guard tail.split(separator: ".").allSatisfy({ $0 == "0" || !$0.hasPrefix("0") }) else { return nil }
        }
        var address = [UInt8](repeating: 0, count: 16)
        guard inet_pton(AF_INET6, text, &address) == 1 else { return nil }
        bytes = address
    }

    /// 最长的一串零（至少两组，一样长取前面的）写成 ::。不能用 inet_ntop，它会把 IPv4 映射地址写成点分十进制。
    var serialized: String {
        let groups = stride(from: 0, to: 16, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
        var longest = 0..<0
        var start = 0
        while start < groups.count {
            let end = groups[start...].firstIndex { $0 != 0 } ?? groups.count
            if end - start > max(longest.count, 1) { longest = start..<end }
            start = max(end, start) + 1
        }
        let hex = groups.map { String($0, radix: 16) }
        if longest.isEmpty { return hex.joined(separator: ":") }
        return hex[..<longest.lowerBound].joined(separator: ":") + "::" + hex[longest.upperBound...].joined(separator: ":")
    }
}
