import XCTest
@testable import AppShell

final class WindowPlacementTests: XCTestCase {
    /// 量基准时用的屏幕：2560×1440，菜单栏 30，程序坞 89。
    private let screen = ScreenArea(
        frame: CGRect(x: 0, y: 0, width: 2560, height: 1440),
        visibleFrame: CGRect(x: 0, y: 89, width: 2560, height: 1321)
    )

    /// 在原版里依次新建窗口量到的位置（AppKit 坐标）：锚点窗口的外框 → 新窗口的左下角。
    func testCascadeMatchesOriginal() {
        let measured: [(anchor: CGRect?, origin: CGPoint)] = [
            (nil, CGPoint(x: 880, y: 420)),
            (window(880, 420), CGPoint(x: 904, y: 396)),
            (window(880, 420), CGPoint(x: 928, y: 372)),
            (window(904, 396), CGPoint(x: 976, y: 324)),
            // 顶到右下角、左上角
            (window(2300, 100), CGPoint(x: 1760, y: 89)),
            (window(-700, 810), CGPoint(x: 0, y: 690)),
            (window(100, 200), CGPoint(x: 244, y: 89)),
            // 错开的距离从左上角算，和锚点窗口多大无关
            (CGRect(x: 100, y: 200, width: 1000, height: 900), CGPoint(x: 268, y: 332)),
            (window(100, 700), CGPoint(x: 292, y: 508)),
            (window(100, 700), CGPoint(x: 316, y: 484)),
            // 最多错开 10 步
            (window(100, 700), CGPoint(x: 340, y: 460)),
            (window(100, 700), CGPoint(x: 340, y: 460)),
            (window(100, 700), CGPoint(x: 340, y: 460)),
            // 窗口全关之后从头来
            (nil, CGPoint(x: 880, y: 420)),
            (window(880, 420), CGPoint(x: 904, y: 396)),
            (window(904, 396), CGPoint(x: 952, y: 348))
        ]
        var placement = WindowPlacement()
        for (index, step) in measured.enumerated() {
            let frame = placement.nextFrame(size: size, anchor: step.anchor, screens: [screen], focusedScreen: screen)
            XCTAssertEqual(frame, CGRect(origin: step.origin, size: size), "第 \(index + 1) 个窗口")
        }
    }

    /// 上次在大屏幕上拉大的，或者字很大：不能伸到菜单栏、程序坞底下，更不能伸出屏幕
    func testBigWindowsShrinkToFitTheScreen() {
        var placement = WindowPlacement()
        let tall = placement.nextFrame(size: CGSize(width: 900.5, height: 1300), anchor: nil, screens: [screen], focusedScreen: nil)
        XCTAssertEqual(tall, CGRect(x: 830, y: 89, width: 901, height: 1300))
        for anchor in [nil, window(880, 420)] {
            let frame = placement.nextFrame(size: CGSize(width: 9000, height: 9000), anchor: anchor, screens: [screen], focusedScreen: screen)
            XCTAssertEqual(frame, screen.visibleFrame)
        }
        // 一块屏幕都没接
        XCTAssertEqual(placement.nextFrame(size: size, anchor: nil, screens: [], focusedScreen: nil).size, size)
    }

    // 以下几条是照 Electron 源码推的，没有多显示器可以实测

    func testStaysOnTheAnchorsScreen() {
        let right = ScreenArea(
            frame: CGRect(x: 2560, y: 360, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 2560, y: 360, width: 1920, height: 1050)
        )
        XCTAssertEqual(second(after: window(2700, 700), screens: [screen, right]).origin, CGPoint(x: 2724, y: 676))
        XCTAssertEqual(second(after: window(3700, 380), screens: [screen, right]).origin, CGPoint(x: 3680, y: 360))
        // 跨在两块屏幕上：算占得多的那块
        XCTAssertEqual(second(after: window(2200, 700), screens: [screen, right]).origin, CGPoint(x: 2560, y: 676))
        XCTAssertEqual(second(after: window(2100, 700), screens: [screen, right]).origin, CGPoint(x: 1760, y: 676))
    }

    func testAnchorOffEveryScreenUsesTheFocusedScreen() {
        XCTAssertEqual(second(after: window(5000, 5000), screens: [screen]).origin, CGPoint(x: 1760, y: 810))
    }

    private let size = CGSize(width: 800, height: 600)

    private func window(_ x: CGFloat, _ y: CGFloat) -> CGRect {
        CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    private func second(after anchor: CGRect, screens: [ScreenArea]) -> CGRect {
        var placement = WindowPlacement()
        return placement.nextFrame(size: size, anchor: anchor, screens: screens, focusedScreen: screens[0])
    }
}
