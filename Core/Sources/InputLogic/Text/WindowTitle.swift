/// 程序设的标题（OSC 0 / 2）→ 窗口上显示的标题
public enum WindowTitle {
    public static let fallback = "S-term"
    private static let maxLength = 200

    /// 标题来自程序输出：去掉控制字符、限制长度、去掉首尾空白；什么都不剩就用默认标题。
    public static func displayed(for title: [UInt16]) -> String {
        let printable = title.filter { !($0.isASCIIControl || (0x80...0x9F).contains($0)) }
        let trimmed = printable.prefix(maxLength).jsTrimmed
        guard !trimmed.isEmpty else { return fallback }
        // 原版改的是网页标题，浏览器会把连着的几个空格并成一个
        let space = UInt16(ascii: " ")
        var collapsed: [UInt16] = []
        for unit in trimmed where !(unit == space && collapsed.last == space) { collapsed.append(unit) }
        return String(decoding: collapsed, as: UTF16.self)
    }
}
