import XCTest
@testable import InputLogic

/// main.js 里主进程那一侧的校验：写进 PTY 的字节、网格大小、响铃
final class PTYInputTests: XCTestCase {
    func testBytesMatchOriginal() throws {
        try compare(with: "ptyinput") { row in
            let text = row.text(1)!
            let bytes = (row[0] == "text" ? PTYInput.text(text) : .legacyMouse(text)).bytes
            let hex = bytes.map { $0.map { String(format: "%02x", Int($0)) }.joined() }
            return hex == (row[2] == "\\-" ? nil : row[2]) ? nil : hex ?? "nil"
        }
    }

    func testLegacyMouseReportIsOneBytePerCoordinate() {
        XCTAssertEqual(PTYInput.legacyMouse([0x1B, 0x5B, 0x4D, 0x20, 0x80, 0x21]).bytes, [0x1B, 0x5B, 0x4D, 0x20, 0x80, 0x21])
        XCTAssertNil(PTYInput.legacyMouse(utf16("rm -rf")).bytes, "只放行鼠标报告")
        XCTAssertNil(PTYInput.text([]).bytes)
    }

    func testSizeMatchesOriginal() throws {
        let special = ["NaN": Double.nan, "Infinity": .infinity, "-Infinity": -.infinity]
        try compare(with: "ptysize") { row in
            let size = PTYSize.clamped(columns: special[row[0]] ?? row.double(0), rows: special[row[1]] ?? row.double(1))
            let actual = size.map { "\($0.columns)x\($0.rows)" }
            return actual == (row[2] == "\\-" ? nil : row[2]) ? nil : actual ?? "nil"
        }
    }

    func testBellMatchesOriginal() throws {
        var bell = BellThrottle()
        try compare(with: "bell") { row in
            let rings = bell.shouldRing(at: row.double(0))
            return rings == row.flag(1) ? nil : "\(rings)"
        }
    }

    func testBellRingsOnceForABurst() {
        var bell = BellThrottle()
        XCTAssertTrue(bell.shouldRing(at: 1_000_000))
        XCTAssertFalse(bell.shouldRing(at: 1_000_199))
        XCTAssertTrue(bell.shouldRing(at: 1_000_200))
        // Date.now() 只到毫秒，小数部分不算
        XCTAssertTrue(bell.shouldRing(at: 1_000_400.1))
        XCTAssertTrue(bell.shouldRing(at: 1_000_600))
    }

    /// 每 0.2 秒看一眼前台，返回在哪几眼提醒了。"x"：命令在跑，"."：shell 在等着敲命令
    private func reminders(_ looks: String) -> [Int] {
        var timer = CommandTimer()
        return looks.enumerated().filter { timer.look(isRunning: $0.element == "x", at: 100 + Double($0.offset) * 0.2) }.map(\.offset)
    }

    func testRemindsOnceWhenALongCommandEnds() {
        let long = String(repeating: "x", count: 26), short = String(repeating: "x", count: 24)
        XCTAssertEqual(reminders("...." + long + "....."), [31])
        XCTAssertEqual(reminders("...." + short + "....."), [])
        XCTAssertEqual(reminders(long + "..." + short + "..." + long + "..."), [27, 83])
        XCTAssertEqual(reminders(String(repeating: ".", count: 50)), [])
        XCTAssertEqual(reminders(long), [])
        // 循环：几条短命令挨着跑，中间 shell 露一下面，算一整条
        XCTAssertEqual(reminders(String(repeating: "xxxx.", count: 10) + "."), [50])
    }
}
