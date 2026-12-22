import AppKit
import XCTest
@testable import TerminalUI

final class WheelTranslatorTests: XCTestCase {
    func testTrackpadDeltaIsNegatedPointDelta() throws {
        var wheel = WheelTranslator()
        let movement = try XCTUnwrap(wheel.movement(of: trackpad(x: 3, y: -12, phase: .changed)))
        XCTAssertEqual(movement.deltaX, -3)
        XCTAssertEqual(movement.deltaY, 12)
        XCTAssertFalse(movement.isMostlyHorizontal)
    }

    func testMouseWheelTickIsFortyPixels() throws {
        var wheel = WheelTranslator()
        let event = scroll(units: .line, x: 0, y: -1)
        let movement = try XCTUnwrap(wheel.movement(of: event))
        XCTAssertEqual(movement.deltaY, -Double(event.deltaY) * 40)
        XCTAssertGreaterThan(movement.deltaY, 0)
    }

    func testPhaseMarkersCarryNothing() {
        var wheel = WheelTranslator()
        for phase in [NSEvent.Phase.mayBegin, .ended, .cancelled] {
            XCTAssertNil(wheel.movement(of: trackpad(x: 0, y: 0, phase: phase)))
        }
    }

    func testHorizontalSwipeLocksVerticalUntilNextGesture() throws {
        var wheel = WheelTranslator()
        _ = wheel.movement(of: trackpad(x: 0, y: 0, phase: .began))
        for _ in 0..<5 { XCTAssertTrue(try XCTUnwrap(wheel.movement(of: trackpad(x: 20, y: 3, phase: .changed))).isMostlyHorizontal) }
        // 同一次手势里偶尔偏一下仍算横向
        XCTAssertTrue(try XCTUnwrap(wheel.movement(of: trackpad(x: 6, y: 8, phase: .changed))).isMostlyHorizontal)
        _ = wheel.movement(of: trackpad(x: 0, y: 0, phase: .ended))
        _ = wheel.movement(of: trackpad(x: 0, y: 0, phase: .began))
        XCTAssertFalse(try XCTUnwrap(wheel.movement(of: trackpad(x: 6, y: 8, phase: .changed))).isMostlyHorizontal)
    }

    private func trackpad(x: Int32, y: Int32, phase: NSEvent.Phase) -> NSEvent {
        let codes: [NSEvent.Phase.RawValue: Int64] = [NSEvent.Phase.began.rawValue: 1, NSEvent.Phase.changed.rawValue: 2, NSEvent.Phase.ended.rawValue: 4,
                                                      NSEvent.Phase.cancelled.rawValue: 8, NSEvent.Phase.mayBegin.rawValue: 128]
        return scroll(units: .pixel, x: x, y: y, phase: codes[phase.rawValue]!)
    }

    private func scroll(units: CGScrollEventUnit, x: Int32, y: Int32, phase: Int64 = 0) -> NSEvent {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)!
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: units == .pixel ? 1 : 0)
        event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        return NSEvent(cgEvent: event)!
    }
}
