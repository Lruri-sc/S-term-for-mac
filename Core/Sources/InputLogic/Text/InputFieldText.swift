/// 键盘来的文字在原版里先落进一个看不见的单行输入框，浏览器在那里把换行处理掉，页面才拿到它。
///
/// 走这条路的：没有预编辑就直接上屏的文字（表情面板、听写、直接出字的输入法）、Shift+Insert 粘贴。
/// 不走的：组字之后上屏的文字、Cmd+V、拖放。
public enum InputFieldText {
    /// 末尾的换行丢掉，中间的换成空格。nil = 没剩下东西，什么都不发。
    public static func flattened(_ text: [UInt16]) -> [UInt16]? {
        guard let last = text.lastIndex(where: { !isLineBreak($0) }) else { return nil }
        var out: [UInt16] = []
        out.reserveCapacity(last + 1)
        for (index, unit) in text[...last].enumerated() {
            if unit == 0x0A, index > 0, text[index - 1] == 0x0D { continue }        // \r\n 只算一个
            out.append(isLineBreak(unit) ? UInt16(ascii: " ") : unit)
        }
        return out
    }

    private static func isLineBreak(_ unit: UInt16) -> Bool { unit == 0x0A || unit == 0x0D }
}
