import Basics
import CoreGraphics
import Raster
import TerminalHost
import XCTest
@_spi(Inspection) @testable import TerminalSurface

/// 配置改了之后，开着的窗口跟着变
final class SettingsChangeTests: XCTestCase {
    /// 各种颜色、样式、宽字符，行都不长，换了字号也不会折行
    private static let output = (1...30).map { "\($0) \u{1B}[3\($0 % 8)mred\u{1B}[9\($0 % 8);4m中文\u{1B}[0;7m inverse\u{1B}[0;1;2m dim\u{1B}[m\r\n" }.joined() + "$ "

    private typealias Change = (inout Settings) -> Void
    private let changes: [(name: String, apply: Change)] = [
        ("字色", { $0.textColor = "#204060" }),
        ("底色", { $0.backgroundColor = "rgb(20, 30, 40)" }),
        ("半透明的底色", { $0.backgroundColor = "#11223380" }),
        ("调色板", { $0.palette = (0..<16).map { RGBA(rgb: UInt32($0) * 0x0F0A05) } }),
        ("光标", { ($0.cursorWidth, $0.cursorHeight, $0.cursorTranslateY, $0.cursorColor) = ("1ch", "4px", "0", "#ff0000") }),
        ("字号", { $0.fontSize = "17px" }),
        ("行高", { $0.lineHeight = "1.7" }),
        ("字体", { $0.fontFamily = "Menlo" }),
        ("回滚行数", { $0.scrollback = 20 })
    ]

    /// 小一点的窗口，画起来快
    private func stage(_ settings: Settings = Stage.settings) -> Stage { Stage(settings, width: 420, height: 260) }

    /// 改完的画面和一开始就用新配置的窗口一样，改回去又和原来一样
    func testLooksLikeANewWindow() {
        for change in changes {
            let stage = stage()
            stage.write(Self.output)
            let original = pixels(stage), grid = stage.gridSize
            stage.apply(change.apply)
            var settings = Stage.settings
            change.apply(&settings)
            let fresh = self.stage(settings)
            fresh.write(Self.output)
            XCTAssertEqual(pixels(stage), pixels(fresh), "\(change.name)：和新开的窗口不一样")
            XCTAssertFalse(stage.hasStalePixels, "\(change.name)：有地方该重画没重画")
            XCTAssertEqual(stage.gridSize.cols, fresh.gridSize.cols, change.name)
            XCTAssertEqual(stage.gridSize.rows, fresh.gridSize.rows, change.name)
            if change.name != "回滚行数" { XCTAssertNotEqual(pixels(stage), original, "\(change.name)：画面没变，等于没测") }

            stage.apply { $0 = Stage.settings }
            XCTAssertEqual(pixels(stage), original, "\(change.name)：改回去和原来不一样")
            XCTAssertEqual(stage.gridSize.cols, grid.cols, change.name)
        }
    }

    /// 全屏程序的画面也一样
    func testFullScreenPrograms() {
        for change in changes {
            let stage = stage()
            stage.write("\u{1B}[?1049h\u{1B}[H\u{1B}[44m header \u{1B}[K\u{1B}[m\r\n\u{1B}[32mbody 中文\u{1B}[m")
            stage.apply(change.apply)
            XCTAssertFalse(stage.hasStalePixels, change.name)
            XCTAssertEqual(stage.visibleLines.prefix(2), [" header", "body 中文"], change.name)
        }
    }

    private func pixels(_ stage: Stage) -> Data { Data(bytes: stage.canvas.memory, count: stage.canvas.bytesPerRow * stage.canvas.height) }

    /// 自己放大过的窗口，在新的字号上照样大那么多
    func testZoomIsKept() {
        let stage = stage()
        for _ in 0..<3 { stage.perform(.fontBigger) }
        stage.apply { $0.fontSize = "30px" }
        XCTAssertEqual(stage.inspector.metrics.fontSize, 33)
        stage.apply { $0.textColor = "#ff0000" }
        XCTAssertEqual(stage.inspector.metrics.fontSize, 33)
        stage.perform(.fontReset)
        XCTAssertEqual(stage.inspector.metrics.fontSize, 30)
    }

    // MARK: 正翻着历史

    func testPlaceInHistoryIsKept() {
        for (name, change) in changes where !["字号", "行高", "字体"].contains(name) {
            let stage = stage()
            stage.write(Self.output)
            stage.inspector.scroll(to: 600)
            stage.settle()
            let lines = stage.visibleLines, original = pixels(stage)
            XCTAssertGreaterThan(stage.gapToBottom, 100)
            stage.apply(change)
            XCTAssertEqual(stage.visibleLines, lines, name)
            XCTAssertFalse(stage.hasStalePixels, name)
            if name == "回滚行数" { XCTAssertEqual(pixels(stage), original, "只裁了看不见的行，画面不该动") }
        }
    }

    func testScrollbackLimit() {
        let stage = stage()
        stage.write(Self.output)
        let screen = stage.surface.terminal.rows
        stage.apply { $0.scrollback = 5 }
        XCTAssertEqual(stage.allLines.count, screen + 5)
        XCTAssertEqual(stage.gapToBottom, 0, accuracy: 1)
        stage.apply { $0.scrollback = 30 }
        stage.write("\r\n" + Self.output)
        XCTAssertEqual(stage.allLines.count, screen + 30)
        XCTAssertFalse(stage.hasStalePixels)
        stage.apply { $0.scrollback = 0 }
        XCTAssertEqual(stage.allLines.count, screen)
        XCTAssertEqual(stage.allLines, stage.visibleLines)
    }

    /// 在全屏程序里改了回滚行数，退出来之后历史也按新的来
    func testScrollbackLimitUnderAFullScreenProgram() {
        let stage = stage()
        stage.write(Self.output)
        let lines = stage.allLines
        stage.write("\u{1B}[?1049h\u{1B}[Hfull screen")
        stage.apply { $0.scrollback = 5 }
        XCTAssertEqual(stage.visibleLines.first, "full screen")
        stage.write("\u{1B}[?1049l")
        XCTAssertEqual(stage.allLines, lines.suffix(stage.surface.terminal.rows + 5))
        XCTAssertFalse(stage.hasStalePixels)
    }

    /// 选中的文字还选着；那几行被裁掉了就算了
    func testSelectionSurvivesTrimming() {
        let stage = stage()
        stage.write((1...60).map { "line \($0)\r\n" }.joined())
        stage.inspector.select(from: (56, 0), to: (56, 7))
        stage.settle()
        XCTAssertEqual(String(decoding: stage.inspector.selectedText, as: UTF16.self), "line 57")
        stage.apply { $0.scrollback = 10 }
        XCTAssertEqual(String(decoding: stage.inspector.selectedText, as: UTF16.self), "line 57")
        stage.write((61...100).map { "line \($0)\r\n" }.joined())
        XCTAssertFalse(stage.hasStalePixels)
    }

    // MARK: 背景图

    /// 图还没读完就又换了一张：晚到的旧图不能盖上去
    func testBackgroundImage() throws {
        var loading: [(path: String, finish: (CGImage) -> Void)] = []
        let stage = Stage(width: 420, height: 260, loadImage: { loading.append(($0, $1)) })
        let plain = pixels(stage)
        XCTAssertTrue(loading.isEmpty)
        stage.apply { $0.backgroundImage = "/a.png" }
        stage.apply { $0.backgroundImage = "/b.png" }
        XCTAssertEqual(loading.map(\.path), ["/a.png", "/b.png"])
        loading[1].finish(try image(0xFF00_FF00))
        stage.settle()
        let green = pixels(stage)
        XCTAssertNotEqual(green, plain)
        loading[0].finish(try image(0xFFFF_0000))
        stage.settle()
        XCTAssertEqual(pixels(stage), green)

        stage.apply { $0.textColor = "#ff0000" }
        XCTAssertEqual(loading.count, 2, "没换图就不用重新读")
        stage.apply { $0 = Stage.settings }
        XCTAssertEqual(pixels(stage), plain, "不要背景图了")
        loading[1].finish(try image(0xFF00_FF00))
        stage.settle()
        XCTAssertEqual(pixels(stage), plain)
        XCTAssertFalse(stage.hasStalePixels)
    }

    private func image(_ color: UInt32) throws -> CGImage {
        let canvas = Canvas(width: 4, height: 4)
        for index in 0..<16 { canvas.memory.assumingMemoryBound(to: UInt32.self)[index] = color }
        return try XCTUnwrap(canvas.makeImage())
    }
}
