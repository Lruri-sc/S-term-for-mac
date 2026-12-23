import XCTest
@testable import TerminalHost

final class JavaScriptTests: XCTestCase {
    private func bits(_ number: Double) -> String { number.isNaN ? "nan" : String(number.bitPattern, radix: 16) }

    func testParseFloat() {
        compare(Fixtures.node.parseFloat) { row in
            let actual = bits(JSText.parseFloat(row.text))
            return actual == row.bits ? nil : "\(row.text.debugDescription) → \(actual)，应为 \(row.bits)"
        }
    }

    func testTrim() {
        compare(Fixtures.node.trim) { row in
            let actual = JSText.trim(row.text)
            return actual == row.result ? nil : "\(row.text.debugDescription) → \(actual.debugDescription)，应为 \(row.result.debugDescription)"
        }
    }

    func testNumberToString() {
        compare(Fixtures.node.numberText) { row in
            let actual = JSText.string(from: Double(bitPattern: UInt64(row.bits, radix: 16)!))
            return actual == row.text ? nil : "\(actual)，应为 \(row.text)"
        }
    }

    // MARK: JSON.parse

    func testJSON() {
        compare(Fixtures.node.json) { row in
            let actual = (try? JSONText.parse(row.text)).map(description)
            return actual == row.value ? nil : "\(row.text.debugDescription) → \(actual ?? "语法错误")，应为 \(row.value ?? "语法错误")"
        }
    }

    /// 和 generate.js 里 describe 的写法一致
    private func description(of value: JSONValue) -> String {
        switch value {
        case .null: return "null"
        case .bool(let value): return String(value)
        case .number(let value): return bits(value)
        case .string(let value): return "\"\(value)\""
        case .array(let elements): return "[" + elements.map(description).joined(separator: ",") + "]"
        case .object(let members):
            return "{" + members.sorted { $0.key < $1.key }.map { "\"\($0.key)\":" + description(of: $0.value) }.joined(separator: ",") + "}"
        }
    }

    /// 嵌得再深也不能把调用栈撑爆，语法照查
    func testDeeplyNestedJSON() throws {
        let depth = 200_000
        let nested = String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
        guard case .array = try JSONText.parse(nested) else { return XCTFail("最外层应该是数组") }
        XCTAssertThrowsError(try JSONText.parse(String(nested.dropLast())))
        XCTAssertThrowsError(try JSONText.parse(String(repeating: "{\"a\":", count: depth)))
    }

    /// 元素再多也只能按个数花时间
    func testLargeJSON() throws {
        let numbers = (0..<200_000).map(String.init)
        let start = Date()
        guard case .array(let elements) = try JSONText.parse("[" + numbers.joined(separator: ",") + "]"),
              case .object(let members) = try JSONText.parse("{" + numbers.map { "\"\($0)\":\($0)" }.joined(separator: ",") + "}") else { return XCTFail() }
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
        XCTAssertEqual(elements.count, 200_000)
        XCTAssertEqual(members.count, 200_000)
        guard case .number(199_999)? = elements.last, case .number(199_999)? = members["199999"] else { return XCTFail() }
    }

    // MARK: path

    func testJoin() {
        compare(Fixtures.node.join) { row in
            let actual = PosixPath.join(row.parts[0], row.parts[1])
            return actual == row.result ? nil : "\(row.parts) → \(actual)，应为 \(row.result)"
        }
    }

    func testFileURLPath() {
        compare(Fixtures.node.fileURL) { row in
            let actual = PosixPath.resolvedForFileURL(row.path)
            return actual == row.result ? nil : "\(row.path) → \(actual)，应为 \(row.result)"
        }
        // $HOME 不是绝对路径时，配置目录和里面的背景图也不是；从当前目录算起
        XCTAssertEqual(PosixPath.resolvedForFileURL("a/../b c/"), FileManager.default.currentDirectoryPath + "/b c/")
    }
}
