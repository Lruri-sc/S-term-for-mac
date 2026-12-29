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
    private static let cascadeStep = 24
    private static let maxCascadeSteps = 10

    private var cascadeIndex = 0

    /// - Parameters:
    ///   - size: 窗口多大，连标题栏。屏幕上放不下就缩小。
    ///   - anchor: 错开的起点窗口；nil 表示现在一个窗口都没有。
    ///   - screens: 所有屏幕，第一块是主屏。
    ///   - focusedScreen: 锚点不在任何一块屏幕上时，按这块屏幕算。
    mutating func nextFrame(size: CGSize, anchor: CGRect?, screens: [ScreenArea], focusedScreen: ScreenArea?) -> CGRect {
        let primary = screens.first?.frame ?? .zero
        let width = Int(size.width.rounded(.up)), height = Int(size.height.rounded(.up))
        let rect: TopLeftRect, screen: ScreenArea?
        if let anchor {
            let from = TopLeftRect(anchor, primaryHeight: primary.maxY)
            screen = Self.screen(matching: from, screens: screens, primaryHeight: primary.maxY) ?? focusedScreen ?? screens.first
            cascadeIndex += 1
            let offset = Self.cascadeStep * min(cascadeIndex, Self.maxCascadeSteps)
            rect = TopLeftRect(x: from.x + offset, y: from.y + offset, width: width, height: height)
        } else {
            screen = screens.first
            // 复位错开的步数，不然用久了新窗口都贴在屏幕角落
            cascadeIndex = 0
            rect = TopLeftRect(
                x: Int(((primary.width - CGFloat(width)) / 2).rounded()),
                y: Int(((primary.height - CGFloat(height)) / 2).rounded()),
                width: width,
                height: height
            )
        }
        // 一块屏幕都没接的时候没有边界可守
        let area = screen.map { TopLeftRect($0.visibleFrame, primaryHeight: primary.maxY) }
        return (area.map(rect.fitted) ?? rect).appKitRect(primaryHeight: primary.maxY)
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

    /// 出了边的挪回 `area` 里，比它大的缩小。
    func fitted(in area: TopLeftRect) -> TopLeftRect {
        let width = min(width, area.width), height = min(height, area.height)
        return TopLeftRect(
            x: max(area.x, min(x, area.x + area.width - width)),
            y: max(area.y, min(y, area.y + area.height - height)),
            width: width,
            height: height
        )
    }

    func intersectionArea(_ other: TopLeftRect) -> Int {
        let overlapWidth = min(x + width, other.x + other.width) - max(x, other.x)
        let overlapHeight = min(y + height, other.y + other.height) - max(y, other.y)
        return overlapWidth > 0 && overlapHeight > 0 ? overlapWidth * overlapHeight : 0
    }
}
