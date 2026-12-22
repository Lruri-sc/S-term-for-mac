import XCTest
@testable import InputLogic

final class MouseReporterTests: XCTestCase {
    /// 事件序列：各种模式、修饰键、坐标、编码方式，加上随机混在一起的拖动和滚轮
    func testEventSequencesMatchOriginal() throws {
        var mouse = MouseReporter()
        try compare(with: "mouse") { row in
            let outcome: MouseOutcome
            var expected = 0            // 期望结果从第几列开始
            switch row[0] {
            case "reset":
                mouse.reset()
                return nil
            case "sgr":
                mouse.usesSGREncoding = row.flag(1)
                return nil
            case "menu":
                let suppressed = MouseReporter.suppressesContextMenu(modifiers: KeyModifiers(rawValue: UInt8(row.int(2))), mode: MouseTrackingMode(rawValue: row[1])!)
                return suppressed == row.flag(3) ? nil : "\(suppressed)"
            default:
                let mode = MouseTrackingMode(rawValue: row[1])!
                let modifiers = KeyModifiers(rawValue: UInt8(row.int(2)))
                let cell = GridCell(column: row.int(3), row: row.int(4))
                switch row[0] {
                case "down":
                    let button = MouseButton(rawValue: row.int(5)) ?? .left           // 侧键都当左键报
                    outcome = mouse.mouseDown(button, modifiers: modifiers, mode: mode) { cell }
                    expected = 6
                case "up":
                    outcome = mouse.mouseUp(modifiers: modifiers, mode: mode) { cell }
                    expected = 5
                case "move":
                    outcome = mouse.mouseMoved(isInsideContainer: row.flag(5), modifiers: modifiers, mode: mode) { cell }
                    expected = 6
                case "wheel":
                    // 表里也有按行给的滚轮
                    let isInRows = row.int(7) != 0
                    outcome = mouse.wheel(row.double(8), rowHeight: isInRows ? 1 : row.double(9), modifiers: modifiers, mode: mode,
                                          isAlternateScreen: row.flag(6), applicationCursorKeys: row.flag(5)) { cell }
                    expected = 10
                default:
                    return "不认识的事件"
                }
            }
            let report: PTYInput? = row.int(expected + 1) == 0 ? nil : row[expected + 2] == "text" ? .text(row.text(expected + 3)!) : .legacyMouse(row.text(expected + 3)!)
            let input = report.map { Array(repeating: $0, count: row.int(expected + 1)) } ?? []
            return outcome == MouseOutcome(input: input, preventsDefault: row.flag(expected)) ? nil : "\(outcome)"
        }
    }

    // MARK: 原版测试里点名的场景

    func testClickInSGREncoding() {
        var mouse = sgrMouse()
        XCTAssertEqual(text(mouse.mouseDown(.left, modifiers: [], mode: .vt200, cell: at(4, 2))), "\u{1B}[<0;5;3M")
        XCTAssertEqual(text(mouse.mouseUp(modifiers: [], mode: .vt200, cell: at(4, 2))), "\u{1B}[<0;5;3m")
        XCTAssertEqual(text(mouse.mouseDown(.right, modifiers: [], mode: .vt200, cell: at(10, 4))), "\u{1B}[<2;11;5M")
        XCTAssertEqual(text(mouse.mouseUp(modifiers: [], mode: .vt200, cell: at(10, 4))), "\u{1B}[<2;11;5m")
    }

    func testShiftClickIsLeftForSelecting() {
        var mouse = sgrMouse()
        XCTAssertEqual(mouse.mouseDown(.left, modifiers: .shift, mode: .vt200, cell: at(4, 2)), .ignored)
        XCTAssertEqual(mouse.mouseUp(modifiers: .shift, mode: .vt200, cell: at(4, 2)), .ignored)
    }

    func testDragReportsMotionAndReleaseOutsideTheContainer() {
        var mouse = sgrMouse()
        XCTAssertEqual(text(mouse.mouseDown(.left, modifiers: [], mode: .drag, cell: at(2, 3))), "\u{1B}[<0;3;4M")
        XCTAssertEqual(mouse.mouseMoved(isInsideContainer: true, modifiers: [], mode: .drag, cell: at(2, 3)).input, [], "还在按下的那一格里")
        XCTAssertEqual(text(mouse.mouseMoved(isInsideContainer: true, modifiers: [], mode: .drag, cell: at(6, 3))), "\u{1B}[<32;7;4M")
        XCTAssertEqual(mouse.mouseMoved(isInsideContainer: true, modifiers: [], mode: .drag, cell: at(6, 3)).input, [], "没换格子不重复报")
        XCTAssertEqual(text(mouse.mouseUp(modifiers: [], mode: .drag, cell: at(6, 3))), "\u{1B}[<0;7;4m")
        XCTAssertEqual(mouse.mouseMoved(isInsideContainer: true, modifiers: [], mode: .drag, cell: at(8, 4)), .ignored, "松开之后不再报拖动")
    }

    func testLegacyEncoding() {
        var mouse = MouseReporter()
        XCTAssertEqual(mouse.mouseDown(.left, modifiers: [], mode: .vt200, cell: at(0, 2)).input, [.legacyMouse(utf16("\u{1B}[M !#"))])
        XCTAssertEqual(mouse.mouseUp(modifiers: [], mode: .vt200, cell: at(0, 2)).input, [.legacyMouse(utf16("\u{1B}[M#!#"))])
        // 第 96 列开始坐标超过 0x7F，必须还是一个字节
        XCTAssertEqual(mouse.mouseDown(.left, modifiers: [], mode: .vt200, cell: at(95, 0)).input.map(\.bytes), [[0x1B, 0x5B, 0x4D, 0x20, 0x80, 0x21]])
    }

    func testWheel() {
        var mouse = sgrMouse()
        let down = mouse.wheel(40, rowHeight: 33, modifiers: [], mode: .vt200, isAlternateScreen: false, applicationCursorKeys: false, cell: at(6, 5))
        XCTAssertEqual(text(down), "\u{1B}[<65;7;6M")
        // alt screen 里没开鼠标跟踪：转成方向键
        mouse = MouseReporter()
        func arrows(_ pixels: Double) -> MouseOutcome {
            mouse.wheel(pixels, rowHeight: 33, modifiers: [], mode: .none, isAlternateScreen: true, applicationCursorKeys: false, cell: at(3, 3))
        }
        XCTAssertEqual(text(arrows(66)), "\u{1B}[B\u{1B}[B")
        XCTAssertEqual(text(arrows(-33)), "\u{1B}[A")
        // 普通屏幕归容器自己滚
        XCTAssertEqual(mouse.wheel(40, rowHeight: 33, modifiers: [], mode: .none, isAlternateScreen: false, applicationCursorKeys: false, cell: at(3, 3)), .ignored)
    }

    func testResetForgetsEncodingAndPressedButton() {
        var mouse = sgrMouse()
        _ = mouse.mouseDown(.left, modifiers: [], mode: .drag, cell: at(0, 0))
        mouse.reset()
        XCTAssertFalse(mouse.usesSGREncoding)
        XCTAssertEqual(mouse.mouseUp(modifiers: [], mode: .drag, cell: at(0, 0)), .ignored)
    }

    private func sgrMouse() -> MouseReporter {
        var mouse = MouseReporter()
        mouse.usesSGREncoding = true
        return mouse
    }

    private func at(_ column: Int, _ row: Int) -> () -> GridCell { { GridCell(column: column, row: row) } }

    private func text(_ outcome: MouseOutcome) -> String {
        outcome.input.map { if case .text(let text) = $0 { return String(decoding: text, as: UTF16.self) } else { return "老式编码" } }.joined()
    }
}
