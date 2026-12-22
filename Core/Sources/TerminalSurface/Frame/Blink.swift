/// 一亮一灭的东西：终端光标、查找框的插入点。都是亮半秒灭半秒，从亮开始
struct Blink {
    private static let interval = 0.5

    let start: Double

    func isVisible(at now: Double) -> Bool { step(at: now).truncatingRemainder(dividingBy: 2) == 0 }

    /// 下一次亮灭变化的时刻
    func nextChange(after now: Double) -> Double { start + (step(at: now) + 1) * Self.interval }

    private func step(at now: Double) -> Double { max(0, ((now - start) / Self.interval).rounded(.down)) }
}
