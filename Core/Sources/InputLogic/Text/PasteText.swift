/// 粘贴（剪贴板、拖进来的文字）→ 发给程序的内容
public enum PasteText {
    private static let start = utf16("\u{1B}[200~")
    private static let end = utf16("\u{1B}[201~")

    /// bracketed 是程序开没开括号粘贴（\e[?2004h）。返回 nil 表示空文本，什么都不发。
    public static func encoded(_ text: [UInt16], bracketed: Bool) -> [UInt16]? {
        guard !text.isEmpty else { return nil }
        let lines = returnsOnly(text)
        guard bracketed else { return lines }
        // 内容自己带一个 ESC[201~ 就能提前结束粘贴，后面的部分会被当成敲进来的命令执行；
        // 有的 shell 收到 \x03 也会提前结束。两个都去掉。
        return start + lines.filter { $0 != 0x1B && $0 != 0x03 } + end
    }

    /// 回车键发的是 \r，粘贴进来的换行也得是 \r：\n 在程序那边是 Ctrl+J，不一定当换行处理。
    private static func returnsOnly(_ text: [UInt16]) -> [UInt16] {
        var out: [UInt16] = []
        out.reserveCapacity(text.count)
        var previous: UInt16 = 0
        for unit in text {
            if unit == 0x0A {
                if previous != 0x0D { out.append(0x0D) }
            } else {
                out.append(unit)
            }
            previous = unit
        }
        return out
    }
}
