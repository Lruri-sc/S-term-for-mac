import CoreGraphics

/// 一块屏幕的矩形，AppKit 坐标（左下原点）。
struct ScreenArea: Equatable {
    var frame: CGRect
    var visibleFrame: CGRect
}

/// 新窗口放在哪儿：没有别的窗口时居中，有的话从锚点窗口往右下错开。
///
/// 原版在"主屏左上角为原点的整数坐标"里算，这里也在同一套坐标里算完再换回来：
/// 取整的时机和方向不同，位置会差一个点。
struct WindowPlacement {
    static let windowWidth = 800
    static let windowHeight = 600
    private static let cascadeStep = 24
    private static let maxCascadeSteps = 10

    private var cascadeIndex = 0

    /// - Parameters:
    ///   - anchor: 错开的起点窗口；nil 表示现在一个窗口都没有。
    ///   - screens: 所有屏幕，第一块是主屏。
    ///   - focusedScreen: 锚点不在任何一块屏幕上时，按这块屏幕算。
    mutating func nextFrame(anchor: CGRect?, screens: [ScreenArea], focusedScreen: ScreenArea?) -> CGRect {
        let primary = screens.first?.frame ?? .zero
        guard let anchor else {
            // 复位错开的步数，不然用久了新窗口都贴在屏幕角落
            cascadeIndex = 0
            return TopLeftRect(
                x: Int(((primary.width - CGFloat(Self.windowWidth)) / 2).rounded()),
                y: Int(((primary.height - CGFloat(Self.windowHeight)) / 2).rounded()),
                width: Self.windowWidth,
                height: Self.windowHeight
            ).appKitRect(primaryHeight: primary.maxY)
        }

        let from = TopLeftRect(anchor, primaryHeight: primary.maxY)
        let screen = Self.screen(matching: from, screens: screens, primaryHeight: primary.maxY) ?? focusedScreen
        let area = TopLeftRect(screen?.visibleFrame ?? primary, primaryHeight: primary.maxY)

        cascadeIndex += 1
        let offset = Self.cascadeStep * min(cascadeIndex, Self.maxCascadeSteps)
        return TopLeftRect(
            x: max(area.x, min(from.x + offset, area.x + area.width - Self.windowWidth)),
            y: max(area.y, min(from.y + offset, area.y + area.height - Self.windowHeight)),
            width: Self.windowWidth,
            height: Self.windowHeight
        ).appKitRect(primaryHeight: primary.maxY)
    }

    /// 和窗口重叠面积最大的那块屏幕；一点都不重叠时返回 nil。
    private static func screen(matching rect: TopLeftRect, screens: [ScreenArea], primaryHeight: CGFloat) -> ScreenArea? {
        var best: ScreenArea?
        var bestArea = 0
        for screen in screens {
            let area = rect.intersectionArea(TopLeftRect(screen.frame, primaryHeight: primaryHeight))
            if area > bestArea {
                bestArea = area
                best = screen
            }
        }
        return best
    }
}

/// 主屏左上角为原点、向下为正的整数矩形（Electron 的屏幕坐标）。
private struct TopLeftRect {
    var x: Int
    var y: Int
    var width: Int
    var height: Int

    init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    init(_ rect: CGRect, primaryHeight: CGFloat) {
        self.init(
            x: Int(rect.origin.x),
            y: Int(primaryHeight - rect.origin.y - rect.height),
            width: Int(rect.width),
            height: Int(rect.height)
        )
    }

    func appKitRect(primaryHeight: CGFloat) -> CGRect {
        CGRect(
            x: CGFloat(x),
            y: primaryHeight - CGFloat(y) - CGFloat(height),
            width: CGFloat(width),
            height: CGFloat(height)
        )
    }

    func intersectionArea(_ other: TopLeftRect) -> Int {
        let overlapWidth = min(x + width, other.x + other.width) - max(x, other.x)
        let overlapHeight = min(y + height, other.y + other.height) - max(y, other.y)
        return overlapWidth > 0 && overlapHeight > 0 ? overlapWidth * overlapHeight : 0
    }
}
