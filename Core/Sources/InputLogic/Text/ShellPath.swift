/// 拖进窗口的文件 → 贴到命令行上的文字
public enum ShellPath {
    /// 几个文件的路径各自转义、空格隔开、末尾带一个空格（和 Terminal.app 一样）。没有可用的路径返回 nil，
    /// 这时该用拖进来的文字。结果还要走 PasteText。
    public static func commandLineText(forDroppedPaths paths: [[UInt16]]) -> [UInt16]? {
        let escapedPaths = paths.filter { !$0.isEmpty }.map(escaped)
        guard !escapedPaths.isEmpty else { return nil }
        return Array(escapedPaths.joined(separator: [UInt16(ascii: " ")])) + [UInt16(ascii: " ")]
    }

    /// 转义一个路径，让 shell 把它当成一个参数
    public static func escaped(_ path: [UInt16]) -> [UInt16] {
        // 反斜杠加换行在 shell 里是续行，换行会被吞掉：带控制字符的只能整个用单引号包。
        if path.contains(where: \.isASCIIControl) { return quoted(path) }
        var out: [UInt16] = []
        out.reserveCapacity(path.count + 8)
        for unit in path {
            if !isSafe(unit) { out.append(UInt16(ascii: "\\")) }
            out.append(unit)
        }
        return out
    }

    private static func quoted(_ path: [UInt16]) -> [UInt16] {
        let quote = UInt16(ascii: "'")
        var out = [quote]
        for unit in path {
            if unit == quote { out += utf16("'\\''") } else { out.append(unit) }
        }
        out.append(quote)
        return out
    }

    private static func isSafe(_ unit: UInt16) -> Bool {
        guard unit < 0x80 else { return true }
        switch Unicode.Scalar(UInt8(unit)) {
        case "A"..."Z", "a"..."z", "0"..."9", "_", "-", ".", "/", ":", "@", "%", "+", "=", ",": return true
        default: return false
        }
    }
}
