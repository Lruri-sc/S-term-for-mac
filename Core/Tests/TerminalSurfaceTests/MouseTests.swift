import InputLogic
import XCTest
@_spi(Inspection) @testable import TerminalSurface

/// 选字、上报给程序、链接、拖放
final class MouseTests: XCTestCase {
    private var stage: Stage!

    override func setUp() { stage = Stage() }
    override func tearDown() { stage = nil }

    // MARK: 选字

    func testDoubleClickSelectsAWord() throws {
        stage.write("one two three\r\n")
        stage.click(at: try XCTUnwrap(stage.point(of: "two", character: 1)), clicks: 2)
        XCTAssertEqual(stage.surface.selectedText, "two")
    }

    func testTripleClickSelectsTheRow() throws {
        stage.write("one two three\r\nnext\r\n")
        stage.click(at: try XCTUnwrap(stage.point(of: "two")), clicks: 3)
        XCTAssertEqual(stage.surface.selectedText.trimmingCharacters(in: .newlines), "one two three")
    }

    func testDraggingSelectsBetweenLetters() throws {
        stage.write("abcdef\r\n")
        let start = try XCTUnwrap(stage.point(of: "b")), end = try XCTUnwrap(stage.point(of: "e"))
        stage.drag(from: CGPoint(x: start.x - 3, y: start.y), to: CGPoint(x: end.x - 3, y: end.y))
        XCTAssertEqual(stage.surface.selectedText, "bcd")
    }

    func testShiftClickExtendsTheSelection() throws {
        stage.write("abcdef\r\n")
        let points = try ["b", "c", "e"].map { text in
            let point = try XCTUnwrap(stage.point(of: text))
            return CGPoint(x: point.x - 3, y: point.y)
        }
        stage.drag(from: points[0], to: points[1])
        stage.wait(1)
        stage.click(at: points[2], .shift)
        XCTAssertEqual(stage.surface.selectedText, "bcd")
    }

    /// 只有零宽字符、又带底色的行里没有一个字，选到它、双击它都不能出错
    func testRowWithoutGlyphs() {
        stage.write("above\r\n\u{1B}[41m\u{200B}\u{1B}[0m\r\nbelow\r\n")
        let row = stage.inspector.rows(margin: 0)[1].frame, middle = CGPoint(x: row.minX + 40, y: row.midY)
        stage.drag(from: CGPoint(x: middle.x, y: row.minY - 15), to: middle)
        stage.drag(from: middle, to: CGPoint(x: middle.x, y: row.maxY + 15))
        stage.click(at: middle, clicks: 3)
        XCTAssertFalse(stage.hasStalePixels)
    }

    // MARK: 上报

    func testButtonsAndDraggingAreReported() throws {
        stage.write("0123456789\r\n0123456789\r\n\u{1B}[?1002h\u{1B}[?1006h")
        let start = try XCTUnwrap(stage.point(of: "2")), end = try XCTUnwrap(stage.point(of: "5"))
        stage.press(at: start)
        stage.move(to: end, held: .left)
        stage.release(at: end)
        XCTAssertEqual(stage.takeSent(), "\u{1B}[<0;3;1M\u{1B}[<32;6;1M\u{1B}[<0;6;1m")
        stage.move(to: start)
        XCTAssertEqual(stage.takeSent(), "", "没按着键的移动不报")
    }

    /// 拖到容器外面松开也要报，不然程序以为键一直按着
    func testReleaseOutsideIsReported() throws {
        stage.write("0123456789\u{1B}[?1002h\u{1B}[?1006h")
        stage.press(at: try XCTUnwrap(stage.point(of: "2")))
        stage.release(at: CGPoint(x: 300, y: 4))
        XCTAssertTrue(stage.takeSent().hasSuffix("m"))
    }

    func testShiftBypassesReporting() throws {
        stage.write("one two\u{1B}[?1000h\u{1B}[?1006h")
        let point = try XCTUnwrap(stage.point(of: "two"))
        for clicks in 1...2 {
            stage.press(at: point, clicks: clicks, .shift)
            stage.release(at: point, clicks: clicks, .shift)
        }
        XCTAssertEqual(stage.takeSent(), "")
        XCTAssertFalse(stage.inspector.selectedText.isEmpty)
    }

    /// 屏幕上方露出来的历史行：行号夹到第一行，列按网格算，不能拿第一行的字去对
    func testHistoryRowsReportGridColumns() {
        stage.write((0..<40).map { "row \($0) with some text\r\n" }.joined() + "\u{1B}[?1000h\u{1B}[?1006h")
        stage.inspector.scroll(to: stage.inspector.scrollTop - 40)
        stage.settle()
        let box = stage.inspector.rows(margin: 0)[1].frame, columnWidth = stage.inspector.metrics.columnWidth
        stage.press(at: CGPoint(x: box.minX + 10.5 * columnWidth, y: box.minY - 5))
        XCTAssertEqual(stage.takeSent(), "\u{1B}[<0;11;1M")
    }

    // MARK: 滚轮

    /// 备用屏里没开鼠标跟踪：滚轮变成方向键，less、vim、man 靠它翻页
    func testWheelBecomesArrowKeysInAlternateScreen() {
        let rowHeight = stage.inspector.metrics.rowHeight
        stage.write("\u{1B}[?1049h")
        stage.wheel(rowHeight * 2)
        XCTAssertEqual(stage.takeSent(), "\u{1B}[B\u{1B}[B")
        stage.write("\u{1B}[?1h")
        stage.wheel(-rowHeight)
        XCTAssertEqual(stage.takeSent(), "\u{1B}OA")
        stage.wheel(rowHeight * 0.6)
        XCTAssertEqual(stage.takeSent(), "", "不满一行的先攒着")
        stage.wheel(rowHeight * 0.6)
        XCTAssertEqual(stage.takeSent(), "\u{1B}OB")
    }

    func testWheelIsReportedToProgramsThatAsk() throws {
        stage.write("0123456789\u{1B}[?1000h\u{1B}[?1006h")
        stage.wheel(-stage.inspector.metrics.rowHeight, at: try XCTUnwrap(stage.point(of: "4")))
        XCTAssertEqual(stage.takeSent(), "\u{1B}[<64;5;1M")
    }

    /// 滚轮交给程序时，指针移到边距上惯性就断了
    func testProgramStopsReceivingMomentumOutside() {
        let rowHeight = stage.inspector.metrics.rowHeight
        stage.write("\u{1B}[?1049h")
        stage.wheel(rowHeight)
        stage.wheel(rowHeight, at: CGPoint(x: 5, y: 5), isMomentum: true)
        XCTAssertEqual(stage.takeSent(), "\u{1B}[B")
    }

    // MARK: 链接

    func testCommandClickOpensLinks() throws {
        let cols = stage.surface.terminal.cols, long = "https://example.com/" + String(repeating: "a", count: cols) + "/end"
        stage.write("see https://example.com/path?x=1, ok\r\n(https://example.org/wiki/A_(b)).\r\n\(long)\r\n"
            + "osc \u{1B}]8;;https://example.net/osc8\u{1B}\\click here\u{1B}]8;;\u{1B}\\ plain\r\n│ box https://example.com/in-box │\r\nftp://example.com/nope\r\n")
        let expected = [
            ("https://example.com/path", "https://example.com/path?x=1"), ("https://example.org", "https://example.org/wiki/A_(b)"), ("/end", long),
            ("click here", "https://example.net/osc8"), ("https://example.com/in-box", "https://example.com/in-box"),
            ("see", nil), ("plain", nil), ("ftp://", nil)
        ] as [(String, String?)]
        for (text, url) in expected {
            let point = try XCTUnwrap(stage.point(of: text, character: 1), text), count = stage.opened.count
            stage.click(at: point)
            XCTAssertEqual(stage.opened.count, count, "没按 Cmd 不打开")
            stage.click(at: point, .command)
            XCTAssertEqual(stage.opened.count > count ? stage.opened.last : nil, url, text)
        }
    }

    func testCommandClickOpensFiles() throws {
        let long = "/tmp/" + String(repeating: "folder", count: 15) + "/my app/main.swift"
        stage.files = ["src/main.swift", "My File.txt", "docs", "/tmp/a b.txt", long]
        stage.write("src/main.swift:12:5: error: nope\r\n-rw-r--r--  1 me  staff  12 Dec 29 02:50 My File.txt\r\ndocs   gone.txt\r\n\(long):7\r\n"
            + "\u{1B}]8;;file:///tmp/a%20b.txt\u{1B}\\marked\u{1B}]8;;\u{1B}\\ \u{1B}]8;;file://elsewhere.example.com/tmp/a%20b.txt\u{1B}\\remote\u{1B}]8;;\u{1B}\\\r\n")
        let expected = [
            ("src/main.swift", "src/main.swift:12:5"), (":12:5", "src/main.swift:12:5"), ("error", nil), ("My File.txt", "My File.txt"), ("docs", "docs"), ("gone.txt", nil),
            ("/tmp/folder", long + ":7"), ("main.swift:7", long + ":7"), ("marked", "/tmp/a b.txt"), ("remote", "file://elsewhere.example.com/tmp/a%20b.txt")
        ] as [(String, String?)]
        for (text, file) in expected {
            let point = try XCTUnwrap(stage.point(of: text, character: 1), text), count = stage.opened.count
            stage.click(at: point, .command)
            XCTAssertEqual(stage.opened.count > count ? stage.opened.last : nil, file, text)
        }
        stage.move(to: try XCTUnwrap(stage.point(of: "My File.txt")), .command)
        XCTAssertEqual(stage.pointer, .link)
        stage.move(to: try XCTUnwrap(stage.point(of: "gone.txt")), .command)
        XCTAssertEqual(stage.pointer, .text)
        XCTAssertFalse(stage.hasStalePixels)
    }

    func testHoveringALinkWithCommand() throws {
        stage.write("see https://example.com\r\n")
        let point = try XCTUnwrap(stage.point(of: "example"))
        stage.move(to: point, .command)
        XCTAssertTrue(stage.inspector.isLinkHovered)
        XCTAssertEqual(stage.pointer, .link)
        stage.move(to: point)
        XCTAssertFalse(stage.inspector.isLinkHovered)
        XCTAssertEqual(stage.pointer, .text)
        XCTAssertFalse(stage.hasStalePixels)
    }

    // MARK: 拖放

    func testDroppedFilesBecomeEscapedPaths() {
        stage.surface.drop(paths: ["/tmp/drop 测试 (1).txt", "/tmp/it's&plain.txt"], text: nil, x: 100, y: 60)
        XCTAssertEqual(stage.takeSent(), "/tmp/drop\\ 测试\\ \\(1\\).txt /tmp/it\\'s\\&plain.txt ")
    }

    func testDroppedTextIsPasted() {
        stage.surface.drop(paths: [], text: "echo one\necho two", x: 100, y: 60)
        XCTAssertEqual(stage.takeSent(), "echo one\recho two")
    }

    /// 按住选中的字停一下再拖，拖出去的是选中的文字；随手一划只是重新点了一下
    func testSelectedTextCanBeDraggedOut() throws {
        stage.write("one two three\r\n")
        let point = try XCTUnwrap(stage.point(of: "two", character: 1)), end = CGPoint(x: point.x + 60, y: point.y + 60)
        stage.click(at: point, clicks: 2)
        stage.wait(1)
        stage.press(at: point)
        stage.wait(0.3)
        stage.move(to: end, held: .left)
        XCTAssertEqual(stage.dragged.map(\.text), ["two"])
        stage.surface.dragOutEnded()
        stage.settle()
        XCTAssertEqual(stage.surface.selectedText, "two")
    }
}
