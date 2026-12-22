/// 同步输出（DEC 2026）：程序用 ESC[?2026h … ESC[?2026l 把一整帧包起来，中间的状态不该上屏，不然重绘时会闪。
/// 引擎只记着这个模式，画不画由这里来守。程序开了不关的话最多等 1 秒，到点照常画。
struct SynchronizedOutput {
    private static let timeout = 1.0

    /// 从什么时候开始等的
    private var since: Double?
    /// 到点要再画一次
    private(set) var deadline: Double?

    /// 这一帧要不要先不画
    mutating func holds(isRequested: Bool, at now: Double) -> Bool {
        guard isRequested else {
            since = nil
            return false
        }
        let start = since ?? now
        since = start
        guard now - start < Self.timeout else { return false }        // 等够了；模式关掉之前都照常画
        if deadline == nil { deadline = start + Self.timeout }
        return true
    }

    /// 到点了返回 true，只返回一次
    mutating func takeTimeout(at now: Double) -> Bool {
        guard let deadline, now >= deadline else { return false }
        self.deadline = nil
        return true
    }

    /// 终端硬重置（RIS）
    mutating func reset() { since = nil }
}
