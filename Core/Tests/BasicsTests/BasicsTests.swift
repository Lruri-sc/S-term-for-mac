import XCTest
@testable import Basics

final class BasicsTests: XCTestCase {
    // 期望值由 node 的 toFixed 生成
    func testToFixedMatchesJS() {
        let cases: [(Double, Int, String)] = [
            (0.125, 2, "0.13"), (0.375, 2, "0.38"), (0.625, 2, "0.63"), (0.875, 2, "0.88"), (1.005, 2, "1.00"),
            (2.5, 0, "3"), (0.5, 0, "1"), (1.5, 0, "2"), (10.235, 2, "10.23"), (28.59375, 2, "28.59"), (28.59375, 4, "28.5938"),
            (-0.125, 2, "-0.13"), (-0.001, 2, "-0.00"), (1.45, 1, "1.4"), (123.456, 3, "123.456"), (0.0005, 3, "0.001"), (0, 2, "0.00")
        ]
        for (value, digits, expected) in cases { XCTAssertEqual(JSNumber.toFixed(value, digits), expected, "\(value) \(digits)") }
    }

    func testLayoutUnitRounding() {
        XCTAssertEqual(LayoutUnit(1.999).raw, 127)
        XCTAssertEqual(LayoutUnit(-1.999).raw, -127)
        XCTAssertEqual(LayoutUnit.ceil(1.001).raw, 65)
        XCTAssertEqual(LayoutUnit(raw: 96).roundInt, 2)
        XCTAssertEqual(LayoutUnit(raw: -96).roundInt, -1)
        XCTAssertEqual(LayoutUnit(raw: -65).floorInt, -2)
        XCTAssertEqual(LayoutUnit(raw: 65).ceilInt, 2)
    }
}
