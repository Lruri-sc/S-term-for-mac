/// 程序用 OSC 7501 报告自己的进展：在干活、做完了、等着用户回话。这里只管挑出该提醒用户的时候。
/// 协议见 https://www.superlogical.com/rex/docs/build/program-status
struct ProgramStatus {
    /// 协议规定的上限：一条报告的长度，同时记着的份数
    private static let maxLength = 4096
    private static let maxRecords = 256

    /// 提醒过了、用户还没回来的那几份。一个程序可以同时报告几件事，各有各的编号，"a/b" 归在 "a" 下面
    private var reminded: Set<String> = []

    /// 收到一份报告，内容是 "state=done:id=build:…"。返回要不要提醒用户
    mutating func receive(_ report: String) -> Bool {
        guard report.utf8.count <= Self.maxLength else { return false }
        var fields: [String: String] = [:]
        for field in report.filter({ !$0.isWhitespace }).split(separator: ":") {
            let parts = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2 { fields[parts[0]] = parts[1] }
        }
        let id = fields["id"] ?? ""
        switch fields["state"] {
        case "blocked", "done", "error":
            if reminded.count >= Self.maxRecords { reminded = [] }
            return reminded.insert(id).inserted
        case "idle", "working": reminded.remove(id)
        case "clear": reminded = reminded.filter { !id.isEmpty && $0 != id && !$0.hasPrefix(id + "/") }
        default: break
        }
        return false
    }

    /// 用户回来了，或者终端重置了
    mutating func reset() { reminded = [] }
}
