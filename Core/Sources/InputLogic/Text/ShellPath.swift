/// 拖进窗口的文件 → 贴到命令行上的文字
public enum ShellPath {
    /// 几个文件的路径各自转义、空格隔开、末尾带一个空格（和 Terminal.app 一样）。没有可用的路径返回 nil，
    /// 这时该用拖进来的文字。结果还要走 PasteText，`bracketed` 和那边一样。
    public static func commandLineText(forDroppedPaths paths: [[UInt16]], bracketed: Bool) -> [UInt16]? {
        let escapedPaths = paths.filter { !$0.isEmpty }.map { escaped($0, bracketed: bracketed) }
        guard !escapedPaths.isEmpty else { return nil }
        return Array(escapedPaths.joined(separator: [UInt16(ascii: " ")])) + [UInt16(ascii: " ")]
    }

    /// 转义一个路径，让 shell 把它当成一个参数
    public static func escaped(_ path: [UInt16], bracketed: Bool) -> [UInt16] {
        // 反斜杠加换行在 shell 里是续行，换行会被吞掉：带控制字符的只能整个用引号包。
        if path.contains(where: \.isASCIIControl) { return bracketed ? quoted(path) : ansiQuoted(path) }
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

    /// 程序没开括号粘贴时，控制字符到了 shell 那里就是按键：Ctrl+U 删掉前面的引号，回车把后面的当命令执行。
    /// 写成 $'\\025' 这样，一个控制字符都不发
    private static func ansiQuoted(_ path: [UInt16]) -> [UInt16] {
        let backslash = UInt16(ascii: "\\"), quote = UInt16(ascii: "'")
        var out = utf16("$'")
        for unit in path {
            if unit.isASCIIControl {
                out.append(backslash)
                for shift in [6, 3, 0] { out.append(UInt16(ascii: "0") + ((unit >> shift) & 7)) }
            } else {
                if unit == quote || unit == backslash { out.append(backslash) }
                out.append(unit)
            }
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
