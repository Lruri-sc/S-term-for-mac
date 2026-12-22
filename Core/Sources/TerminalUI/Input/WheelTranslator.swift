import AppKit

/// 滚轮 / 触控板事件 → 滚动量，取值规则照 Chromium 的 WebMouseWheelEventBuilder 和 MouseWheelRailsFilterMac。
struct WheelTranslator {
    struct Movement {
        /// CSS px，向右、向下为正
        var deltaX: Double
        var deltaY: Double
        /// 基本上是横着划的：竖直方向那一点位移不该带动画面
        var isMostlyHorizontal: Bool
        /// 不是一次划动的头一个事件。普通滚轮拨一格算一次
        var continuesGesture: Bool
    }

    /// 普通滚轮拨一格滚多少
    private static let pixelsPerTick = 40.0
    private var decayedX = 0.0
    private var decayedY = 0.0

    /// nil：只是滚动开始 / 结束的标记，没有内容
    mutating func movement(of event: NSEvent) -> Movement? {
        guard let source = event.cgEvent else { return nil }
        let x: Double, y: Double
        if source.getIntegerValueField(.scrollWheelEventIsContinuous) != 0 {
            x = Double(source.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
            y = Double(source.getIntegerValueField(.scrollWheelEventPointDeltaAxis1))
        } else {
            x = Double(event.deltaX) * Self.pixelsPerTick
            y = Double(event.deltaY) * Self.pixelsPerTick
        }
        let isHorizontal = updateRails(x: abs(x), y: abs(y), phase: event.phase, momentum: event.momentumPhase)
        let markers: NSEvent.Phase = [.mayBegin, .ended, .cancelled]
        guard event.phase.isDisjoint(with: markers), event.momentumPhase.isDisjoint(with: markers) else { return nil }
        let hasPhase = !(event.phase.isEmpty && event.momentumPhase.isEmpty)
        return Movement(deltaX: -x, deltaY: -y, isMostlyHorizontal: isHorizontal, continuesGesture: hasPhase && event.phase != .began)
    }

    private mutating func updateRails(x: Double, y: Double, phase: NSEvent.Phase, momentum: NSEvent.Phase) -> Bool {
        guard !(phase.isEmpty && momentum.isEmpty) else { return false }          // 普通滚轮没有阶段，不锁方向
        if phase == .began { (decayedX, decayedY) = (0, 0) }
        guard x != 0 || y != 0 else { return false }
        decayedX = decayedX * 0.8 + x
        decayedY = decayedY * 0.8 + y
        return decayedX > decayedY && decayedY * 2 <= decayedX
    }
}
