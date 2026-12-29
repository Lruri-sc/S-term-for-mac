/// 窗口标题。程序给窗口起了名字（OSC 0 / 2）就用它的；没起就写当前目录，加上前台在跑的程序
public struct WindowTitle {
    public static let fallback = "S-term"
    private static let maxLength = 200

    private var name = ""
    /// 起名字的那个任务（进程组）。刚起的时候还没去看是谁，是 nil
    private var namer: Int32?

    public init() {}

    /// 程序给窗口起了名字。空的、只有控制字符的，是不要名字了
    public mutating func rename(to name: String) { (self.name, namer) = (name, nil) }

    /// 现在该写什么。`job`、`shell`：前台的和登录 shell 的进程组，一样就是 shell 在等着敲命令。
    /// shell 起的名字一直留着；别的程序起的只在它占着前台时用，不然 ssh 退出之后，窗口还写着远端的名字
    public mutating func text(job: Int32, shell: Int32, program: String?, directory: String?, home: String) -> String {
        if namer == nil { namer = job }
        if namer == job || namer == shell, let name = Self.cleaned(Array(name.utf16)) { return name }
        return Self.describing(program: program, in: directory, home: home)
    }

    /// "目录 — 程序"。目录的写法和 Ghostty、kitty 一样：家目录写成 ~，超过三段的只留最后三段
    public static func describing(program: String? = nil, in directory: String?, home: String) -> String {
        let path = directory.map { $0 == home || $0.hasPrefix(home + "/") ? "~" + $0.dropFirst(home.count) : $0 }
        let parts = path?.split(separator: "/") ?? []
        let folder = parts.count > 3 ? "…/" + parts.suffix(3).joined(separator: "/") : path
        return cleaned(Array([folder, program].compactMap { $0 }.joined(separator: " — ").utf16)) ?? fallback
    }

    /// 这些名字都是外面来的：去掉控制字符、限制长度、去掉首尾空白；什么都不剩就是 nil。
    static func cleaned(_ name: [UInt16]) -> String? {
        let printable = name.filter { !($0.isASCIIControl || (0x80...0x9F).contains($0)) }
        let trimmed = printable.prefix(maxLength).jsTrimmed
        guard !trimmed.isEmpty else { return nil }
        // 原版改的是网页标题，浏览器会把连着的几个空格并成一个
        let space = UInt16(ascii: " ")
        var collapsed: [UInt16] = []
        for unit in trimmed where !(unit == space && collapsed.last == space) { collapsed.append(unit) }
        return String(decoding: collapsed, as: UTF16.self)
    }
}
