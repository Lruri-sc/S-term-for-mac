import Foundation

/// WHATWG URL 标准（浏览器和 Node 的 new URL）里 http / https 的部分。
///
/// 不用 Foundation 的 URL：它对反斜杠、空格、缺斜杠、IPv4 简写、端口这些的宽容程度和浏览器不一样，
/// 会把原版能打开的网址判成无效，或者打开到别处去。
struct WebURL: Equatable {
    enum Scheme: String {
        case http, https
        var defaultPort: Int { self == .http ? 80 : 443 }
    }

    var scheme: Scheme
    var username: String
    var password: String
    var host: String
    /// 默认端口存成 nil
    var port: Int?
    var path: [String]
    var query: String?
    var fragment: String?

    /// 不是 http / https、或者标准认为无效的，返回 nil
    init?(_ text: [UInt16]) {
        var rest = Self.cleaned(text)[...]

        guard let colon = rest.firstIndex(of: ":"),
              let scheme = Scheme(rawValue: String(String.UnicodeScalarView(rest[..<colon])).lowercasedASCII) else { return nil }
        self.scheme = scheme
        rest = rest[(colon + 1)...]

        // "https:/x"、"https:x"、"https:\\x" 都当成 https://x
        rest = rest.drop { $0 == "/" || $0 == "\\" }
        let authorityEnd = rest.firstIndex { "/\\?#".unicodeScalars.contains($0) } ?? rest.endIndex
        guard let authority = Authority(rest[..<authorityEnd], defaultPort: scheme.defaultPort) else { return nil }
        (username, password, host, port) = (authority.username, authority.password, authority.host, authority.port)
        rest = rest[authorityEnd...]

        let fragmentStart = rest.firstIndex(of: "#")
        fragment = fragmentStart.map { PercentEncoding.encode(rest[($0 + 1)...], .fragment) }
        rest = rest[..<(fragmentStart ?? rest.endIndex)]
        let queryStart = rest.firstIndex(of: "?")
        query = queryStart.map { PercentEncoding.encode(rest[($0 + 1)...], .query) }
        path = Self.pathSegments(rest[..<(queryStart ?? rest.endIndex)])
    }

    /// URL 对象的 href
    var href: String {
        var out = scheme.rawValue + "://"
        if !username.isEmpty || !password.isEmpty {
            out += username
            if !password.isEmpty { out += ":" + password }
            out += "@"
        }
        out += host
        if let port { out += ":\(port)" }
        for segment in path { out += "/" + segment }
        if let query { out += "?" + query }
        if let fragment { out += "#" + fragment }
        return out
    }

    /// 首尾的控制字符和空格不算网址的一部分，中间的制表符和换行直接去掉
    private static func cleaned(_ text: [UInt16]) -> [Unicode.Scalar] {
        let scalars = Array(String(decoding: text, as: UTF16.self).unicodeScalars)
        guard let first = scalars.firstIndex(where: { $0.value > 0x20 }), let last = scalars.lastIndex(where: { $0.value > 0x20 }) else { return [] }
        return scalars[first...last].filter { $0 != "\t" && $0 != "\n" && $0 != "\r" }
    }

    private static func pathSegments(_ text: ArraySlice<Unicode.Scalar>) -> [String] {
        var segments: [String] = []
        // 开头的那个斜杠不算；中间的反斜杠等同斜杠
        let raw = text.dropFirst().split(omittingEmptySubsequences: false) { $0 == "/" || $0 == "\\" }
        for (index, slice) in raw.enumerated() {
            let segment = PercentEncoding.encode(slice, .path)
            let isLast = index == raw.count - 1
            switch segment.lowercasedASCII.replacingPercentEncodedDots {
            case "..":
                if !segments.isEmpty { segments.removeLast() }
                if isLast { segments.append("") }
            case ".":
                if isLast { segments.append("") }
            default:
                segments.append(segment)
            }
        }
        return segments
    }
}

/// 用户名、密码、主机、端口
private struct Authority {
    let username: String
    let password: String
    let host: String
    let port: Int?

    init?(_ text: ArraySlice<Unicode.Scalar>, defaultPort: Int) {
        var hostAndPort = text
        if let at = text.lastIndex(of: "@") {      // 最后一个 @ 之前全是用户名密码，里面的 @ 转义掉
            let credentials = text[..<at]
            hostAndPort = text[(at + 1)...]
            let colon = credentials.firstIndex(of: ":")
            username = PercentEncoding.encode(credentials[..<(colon ?? credentials.endIndex)], .userinfo)
            password = colon.map { PercentEncoding.encode(credentials[($0 + 1)...], .userinfo) } ?? ""
        } else {
            username = ""
            password = ""
        }

        let portColon = Self.portSeparator(in: hostAndPort)
        guard let host = WebHost.serialized(hostAndPort[..<(portColon ?? hostAndPort.endIndex)]) else { return nil }
        self.host = host
        guard let portColon else {
            port = nil
            return
        }
        var value = 0
        for digit in hostAndPort[(portColon + 1)...] {
            guard ("0"..."9").contains(digit) else { return nil }
            value = value * 10 + Int(digit.value - 0x30)
            guard value <= 0xFFFF else { return nil }
        }
        // "host:" 后面什么都没有，和写了默认端口一样，都不出现在结果里
        port = portColon + 1 == hostAndPort.endIndex || value == defaultPort ? nil : value
    }

    /// 方括号（IPv6）外面的第一个冒号
    private static func portSeparator(in text: ArraySlice<Unicode.Scalar>) -> Int? {
        var isInsideBrackets = false
        return text.indices.first { index in
            switch text[index] {
            case "[": isInsideBrackets = true
            case "]": isInsideBrackets = false
            case ":": return !isInsideBrackets
            default: break
            }
            return false
        }
    }
}

extension String {
    /// 只动 A–Z
    fileprivate var lowercasedASCII: String {
        String(String.UnicodeScalarView(unicodeScalars.map { ("A"..."Z").contains($0) ? Unicode.Scalar($0.value + 0x20)! : $0 }))
    }

    fileprivate var replacingPercentEncodedDots: String {
        utf8.count <= 6 ? replacingOccurrences(of: "%2e", with: ".") : self
    }
}
