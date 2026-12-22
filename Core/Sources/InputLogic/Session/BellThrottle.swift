/// 响铃节流：连着来一串（cat 了个二进制文件）只响一声。
///
/// 原版的计时在主进程里，所有窗口共用一个，所以整个 app 也只该有一个实例。
public struct BellThrottle {
    private static let intervalMilliseconds = 200.0

    private var lastRing = 0.0

    public init() {}

    /// 来了一个 BEL，该不该出声。milliseconds 是 1970 年以来的毫秒数（对应 Date.now()）。
    public mutating func shouldRing(at milliseconds: Double) -> Bool {
        let now = milliseconds.rounded(.down)
        guard now - lastRing >= Self.intervalMilliseconds else { return false }
        lastRing = now
        return true
    }
}
