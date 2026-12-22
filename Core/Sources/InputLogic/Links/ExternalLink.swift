import Foundation

/// 终端里点开的链接 → 交给系统打开的网址。终端输出是不可信文本，只放行 http / https。
public enum ExternalLink {
    private static let maxLength = 4096

    /// 太长、不是 http / https、或者浏览器认为无效的返回 nil。结果可以直接交给 NSWorkspace 打开。
    public static func url(for link: [UInt16]) -> URL? {
        address(for: link).flatMap(URL.init(string:))
    }

    static func address(for link: [UInt16]) -> String? {
        guard link.count <= maxLength, var url = WebURL(link) else { return nil }
        // 浏览器放过、系统的 URL 却不收的字符，再转义一遍
        url.host = url.host.replacingOccurrences(of: "*", with: "%2A")
        guard !url.host.contains(where: "\"`{}".contains) else { return nil }
        url.username = escapedForSystem(url.username, alsoEscaping: "'")
        url.password = escapedForSystem(url.password, alsoEscaping: "'")
        url.path = url.path.map { escapedForSystem($0) }
        url.query = url.query.map { escapedForSystem($0) }
        url.fragment = url.fragment.map { escapedForSystem($0) }
        return url.href
    }

    /// 已经是 %XX 的保留，孤零零的百分号转成 %25
    private static func escapedForSystem(_ text: String, alsoEscaping extra: String = "") -> String {
        let reserved = Array(("\"#%<>[\\]^`{|}" + extra).utf8)
        let bytes = Array(text.utf8)
        var out = ""
        for (index, byte) in bytes.enumerated() {
            let isEscape = byte == UInt8(ascii: "%") && index + 2 < bytes.count
                && PercentEncoding.hexValue(bytes[index + 1]) != nil && PercentEncoding.hexValue(bytes[index + 2]) != nil
            if isEscape || !reserved.contains(byte) {
                out.unicodeScalars.append(Unicode.Scalar(byte))
            } else {
                out += PercentEncoding.encoded(byte)
            }
        }
        return out
    }
}
