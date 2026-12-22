import Foundation

/// 滚到顶、滚到底时的动画（⌘↑ / ⌘↓）。时长和曲线照 Blink：150 毫秒，ease-in-out
struct SmoothScroll {
    private static let duration = 0.15

    let from: Double
    let to: Double
    let start: Double

    func isFinished(at now: Double) -> Bool { now - start >= Self.duration }

    func position(at now: Double) -> Double {
        let progress = max(0, min(1, (now - start) / Self.duration))
        return from + (to - from) * Self.eased(progress)
    }

    /// cubic-bezier(0.42, 0, 0.58, 1)：给定横坐标求纵坐标
    private static func eased(_ x: Double) -> Double {
        if x <= 0 || x >= 1 { return x }
        func point(_ t: Double, _ first: Double, _ second: Double) -> Double {
            3 * (1 - t) * (1 - t) * t * first + 3 * (1 - t) * t * t * second + t * t * t
        }
        var (low, high) = (0.0, 1.0)
        for _ in 0..<40 {
            let middle = (low + high) / 2
            if point(middle, 0.42, 0.58) < x { low = middle } else { high = middle }
        }
        return point((low + high) / 2, 0, 1)
    }
}
