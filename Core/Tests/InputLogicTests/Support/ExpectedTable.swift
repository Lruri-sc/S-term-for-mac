import Foundation
import XCTest

/// 期望表里的一行。
///
/// 期望表在 ../InputLogicFixtures/*.tsv，来自原版：renderer.js / main.js 里的函数原样抽出来跑，或者往原版那份
/// Chromium 里真的送按键、标题、链接，记下结果。一行一条，制表符分列；可见 ASCII 原样写，其余写成 \uXXXX，\- 表示没有。
struct ExpectedRow {
    let source: Substring
    private let columns: [Substring]

    init(_ source: Substring) {
        self.source = source
        columns = source.split(separator: "\t", omittingEmptySubsequences: false)
    }

    var count: Int { columns.count }

    /// 表里原样的写法，用在只有 ASCII 的列上
    subscript(_ column: Int) -> String { String(columns[column]) }

    func text(_ column: Int) -> [UInt16]? {
        let field = Array(columns[column].utf8)
        if field == Array("\\-".utf8) { return nil }
        var units: [UInt16] = []
        var index = 0
        while index < field.count {
            if field[index] == UInt8(ascii: "\\") {
                units.append(UInt16(String(decoding: field[(index + 2)..<(index + 6)], as: UTF8.self), radix: 16)!)
                index += 6
            } else {
                units.append(UInt16(field[index]))
                index += 1
            }
        }
        return units
    }

    func int(_ column: Int) -> Int { Int(columns[column])! }
    func double(_ column: Int) -> Double { Double(columns[column])! }
    func flag(_ column: Int) -> Bool { columns[column] == "1" }

    static func load(_ table: String) throws -> [ExpectedRow] {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = tests.appendingPathComponent("InputLogicFixtures/\(table).tsv")
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(ExpectedRow.init)
    }
}

extension XCTestCase {
    /// 逐行比对。mismatch 返回实际结果的文字表示，nil 表示和期望一致。只列前几条不一致的，免得刷屏。
    func compare(with table: String, file: StaticString = #filePath, line: UInt = #line, mismatch: (ExpectedRow) throws -> String?) throws {
        let rows = try ExpectedRow.load(table)
        XCTAssertFalse(rows.isEmpty, "\(table) 是空的", file: file, line: line)
        var mismatches: [String] = []
        for row in rows {
            if let actual = try mismatch(row) { mismatches.append("期望 \(row.source)\n实际 \(actual)") }
        }
        XCTAssert(mismatches.isEmpty, "\(table)：\(rows.count) 行里有 \(mismatches.count) 行不一致\n" + mismatches.prefix(5).joined(separator: "\n"), file: file, line: line)
    }
}

func utf16(_ text: String) -> [UInt16] { Array(text.utf16) }

/// 码元数组的可读写法，和期望表一致
func readable(_ text: (some Sequence<UInt16>)?) -> String {
    guard let text else { return "\\-" }
    return text.map { (0x20..<0x7F).contains($0) && $0 != 0x5C ? String(Unicode.Scalar(UInt8($0))) : String(format: "\\u%04x", Int($0)) }.joined()
}
