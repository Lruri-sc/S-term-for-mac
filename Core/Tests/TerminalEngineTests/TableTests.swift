import XCTest
@testable import TerminalEngine

/// 查找表和原版逐项比对
final class TableTests: XCTestCase {
    private let tables = Fixtures.shared.tables

    /// 全部 1,114,112 个码点的宽度
    func testCharacterWidths() {
        for version in [UnicodeVersion.v6, UnicodeVersion.v11] {
            let expected = Tables.expand(tables.widths[version.name]!, count: 0x110000)
            let mismatches = (0..<0x110000).filter { version.wcwidth(UInt32($0)) != expected[$0] }
            XCTAssertEqual(mismatches.prefix(10).map { String($0, radix: 16) }, [], "Unicode \(version.name)，共 \(mismatches.count) 个不一致")
        }
    }

    func testParserTransitions() {
        let expected = Tables.expand(tables.transitions, count: TransitionTable.length)
        XCTAssertEqual((0..<TransitionTable.length).map { UInt32(VT500_TRANSITION_TABLE[$0]) }, expected)
    }

    /// 选中每个字符集，把可见的 ASCII 都打一遍
    func testCharsets() {
        XCTAssertEqual(Set(tables.charsets.keys), Set(CHARSETS.keys.map(String.init)))
        let printable = String(decoding: (0x20..<0x7F).map { UInt8($0) }, as: UTF8.self)
        for (flag, expected) in tables.charsets {
            let term = Terminal(cols: printable.count, rows: 1, scrollback: 0)
            term.write("\u{1B}(\(flag)\(printable)")
            XCTAssertEqual(term.buffer.active.getLine(0)?.translateToString(trimRight: false), Array(expected.utf16), "字符集 \(flag)")
        }
    }

    func testColorSpecs() {
        for color in tables.colors {
            XCTAssertEqual(parseColor(color.spec).map { [$0.red, $0.green, $0.blue] }, color.rgb, color.spec)
        }
    }

    /// OSC 4 / 10 / 11 / 12 / 104 / 110 / 111 / 112
    func testColorRequests() {
        for row in tables.colorRequests {
            let term = Terminal(cols: 2, rows: 1, scrollback: 0)
            var events: [String] = []
            term.core.inputHandler.onColor = { events.append($0.map(self.describe).joined(separator: "; ")) }
            term.write("\u{1B}]\(row.input)\u{07}")
            XCTAssertEqual(events, row.events, row.input)
        }
    }

    private func describe(_ request: ColorRequest) -> String {
        switch request {
        case .report(let index): return "report \(index)"
        case .set(let index, let color): return "set \(index) \(color.red),\(color.green),\(color.blue)"
        case .restore(let index): return "restore" + (index.map { " \($0)" } ?? "")
        }
    }

    /// 内容太长的 OSC / DCS 整条作废，不影响下一条
    func testPayloadLimits() {
        for row in tables.payloadLimits {
            let term = Terminal(cols: 2, rows: 1, scrollback: 0)
            var received: Int?
            term.parser.registerOscHandler(7) { received = $0.utf8.count; return true }
            term.parser.registerDcsHandler(intermediates: "+", final: "q") { data, _ in received = data.utf8.count; return true }
            func send(_ payload: [UInt32]) -> Int? {
                received = nil
                term.write(row.introducer)
                payload.withUnsafeBufferPointer(term.write(utf32:))
                term.write("\u{1B}\\")
                return received
            }
            XCTAssertEqual(send([UInt32](repeating: 0x78, count: row.length)), row.received, "\(row.length)")
            XCTAssertEqual(send([0x61, 0x62]), row.next, "\(row.length) 之后")
        }
    }

    /// 起止列落在宽字符中间、超出行尾、起点在终点后面，都按原版来
    func testLineText() throws {
        let table = tables.text
        let term = Terminal(cols: table.cols, rows: 1, scrollback: 0)
        term.write(table.input)
        let line = try XCTUnwrap(term.buffer.active.getLine(0))
        XCTAssertEqual((0..<table.cols).map(line.codepoint), table.codes)
        for slice in table.slices {
            let fields = slice.split(separator: " ", omittingEmptySubsequences: false)
            let text = line.translateToString(trimRight: fields[0] == "1", startCol: Int(fields[1])!, endCol: Int(fields[2])!)
            let hex = text.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
            XCTAssertEqual(hex, String(fields[3]), slice)
        }
    }
}
