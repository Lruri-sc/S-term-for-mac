import AppKit
import XCTest
@testable import TerminalUI

final class SystemHotkeysTests: XCTestCase {
    private func hotkey(_ keyCode: Int, _ modifiers: NSEvent.ModifierFlags, enabled: Bool = true) -> [String: Any] {
        ["enabled": NSNumber(value: enabled), "value": ["type": "standard", "parameters": [65535, keyCode, Int(modifiers.rawValue)]] as [String: Any]]
    }

    func testMissionControlSpaceSwitchIsReserved() {
        let hotkeys = SystemHotkeys(["79": hotkey(123, [.control, .function])])
        XCTAssertTrue(hotkeys.contains(keyCode: 123, modifiers: [.control, .function]))
        XCTAssertFalse(hotkeys.contains(keyCode: 123, modifiers: [.control]))
        XCTAssertFalse(hotkeys.contains(keyCode: 124, modifiers: [.control, .function]))
    }

    func testDisabledHotkeyBelongsToTheTerminal() {
        let hotkeys = SystemHotkeys(["79": hotkey(123, [.control, .function], enabled: false)])
        XCTAssertFalse(hotkeys.contains(keyCode: 123, modifiers: [.control, .function]))
    }

    func testWindowCyclingIsReservedByDefaultAndWithShift() {
        let hotkeys = SystemHotkeys([:])
        XCTAssertTrue(hotkeys.contains(keyCode: 50, modifiers: .command))
        XCTAssertTrue(hotkeys.contains(keyCode: 50, modifiers: [.command, .shift]))
        XCTAssertFalse(hotkeys.contains(keyCode: 50, modifiers: []))
    }

    func testUserCanTurnWindowCyclingOff() {
        let hotkeys = SystemHotkeys(["27": hotkey(50, .command, enabled: false)])
        XCTAssertFalse(hotkeys.contains(keyCode: 50, modifiers: .command))
    }

    func testKeysWithoutRealModifiersAreNeverReserved() {
        let hotkeys = SystemHotkeys(["36": hotkey(103, .function), "80": hotkey(123, [.control, .shift]), "82": hotkey(124, [.control, .shift])])
        XCTAssertFalse(hotkeys.contains(keyCode: 103, modifiers: .function))
        XCTAssertFalse(hotkeys.contains(keyCode: 123, modifiers: [.control, .shift]))
        XCTAssertFalse(hotkeys.contains(keyCode: 124, modifiers: [.control, .shift]))
    }

    func testMalformedEntriesAreSkipped() {
        let hotkeys = SystemHotkeys(["1": "x", "2": ["enabled": true], "3": ["enabled": true, "value": ["type": "button", "parameters": [1, 2]] as [String: Any]] as [String: Any]])
        XCTAssertTrue(hotkeys.contains(keyCode: 50, modifiers: .command))
    }
}
