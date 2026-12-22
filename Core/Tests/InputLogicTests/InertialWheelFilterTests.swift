import XCTest
@testable import InputLogic

final class InertialWheelFilterTests: XCTestCase {
    func testEventSequencesMatchOriginal() throws {
        var filter = InertialWheelFilter()
        try compare(with: "wheelstream") { row in
            switch row[0] {
            case "reset": filter = InertialWheelFilter()
            case "key": filter.noteKeyboardInput(at: row.double(1))
            default:
                let absorbed = filter.absorbsWheel(at: row.double(1))
                return absorbed == row.flag(2) ? nil : "\(absorbed)"
            }
            return nil
        }
    }

    /// 上翻途中敲回车：同一串余下的事件全部吃掉，停顿之后再滚照常
    func testKeyPressAbsorbsTheRestOfTheStream() {
        var filter = InertialWheelFilter()
        for step in 0..<4 { XCTAssertFalse(filter.absorbsWheel(at: Double(step) * 16)) }
        filter.noteKeyboardInput(at: 50)
        for step in 4..<12 { XCTAssertTrue(filter.absorbsWheel(at: Double(step) * 16)) }
        XCTAssertFalse(filter.absorbsWheel(at: 11 * 16 + 100))
    }

    func testKeyPressWithoutRecentWheelAbsorbsNothing() {
        var filter = InertialWheelFilter()
        filter.noteKeyboardInput(at: 0)
        XCTAssertFalse(filter.absorbsWheel(at: 10))
    }
}
