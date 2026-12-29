/// 命令跑了很久才结束，该提醒一声：用户多半已经去看别的了。
public struct CommandTimer {
    /// 至少跑了这么多秒才提醒，和 Ghostty 的默认值一样
    private static let longEnough = 5.0

    private var start: Double?
    /// 命令还没算结束，但 shell 已经在前台了，是从什么时候开始的
    private var end: Double?

    public init() {}

    /// 看了一眼前台。`isRunning`：在前台的是命令，不是 shell。返回要不要提醒。
    /// 循环里两条命令之间，shell 也会到前台来一瞬间，所以连着两眼都是 shell 才算结束
    public mutating func look(isRunning: Bool, at seconds: Double) -> Bool {
        guard !isRunning else {
            start = start ?? seconds
            end = nil
            return false
        }
        guard let start else { return false }
        guard let end else {
            end = seconds
            return false
        }
        self = CommandTimer()
        return end - start >= Self.longEnough
    }
}
