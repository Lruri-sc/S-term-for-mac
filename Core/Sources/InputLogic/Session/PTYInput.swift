/// 一次要写进 PTY 的输入
public enum PTYInput: Equatable {
    /// 按键、粘贴、SGR 鼠标报告、查询应答……一律按 UTF-8 写
    case text([UInt16])
    /// 老式鼠标报告（ESC [ M 加三个字符）：坐标编码成单字节，超过 0x7F 也不能走 UTF-8
    case legacyMouse([UInt16])

    /// 真正写进 PTY 的字节。nil = 丢弃，不写：空串，或者格式不对的老式鼠标报告。
    public var bytes: [UInt8]? {
        switch self {
        case .text(let text):
            guard !text.isEmpty else { return nil }
            return Array(String(decoding: text, as: UTF16.self).utf8)
        case .legacyMouse(let report):
            guard report.count == 6, report.starts(with: utf16("\u{1B}[M")), report.dropFirst(3).allSatisfy({ (0x20...0xFF).contains($0) }) else { return nil }
            return report.map { UInt8($0) }
        }
    }
}

/// 告诉 PTY 的网格大小
public enum PTYSize {
    private static let maximum = 999.0

    /// 向下取整并封顶 999；不是有限数或者小于 1 时返回 nil，这次调整作废。
    public static func clamped(columns: Double, rows: Double) -> (columns: Int, rows: Int)? {
        guard columns.isFinite, rows.isFinite, columns >= 1, rows >= 1 else { return nil }
        return (Int(min(maximum, columns.rounded(.down))), Int(min(maximum, rows.rounded(.down))))
    }
}
