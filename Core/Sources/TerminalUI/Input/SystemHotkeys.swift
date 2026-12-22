import AppKit
import Carbon.HIToolbox

/// 系统占用的快捷键（切换窗口、切换桌面、截屏……）。这些键即使到了窗口手里也不归终端，规则照 Chromium 的 SystemHotkeyMap。
struct SystemHotkeys {
    static let current = SystemHotkeys(savedHotkeys())

    private struct Hotkey: Hashable {
        let keyCode: UInt16
        let modifiers: UInt
    }
    private var reserved: Set<Hotkey> = []

    init(_ userHotkeys: [String: Any]?) {
        guard let userHotkeys else { return }
        // ⌘` 不一定写在配置里，但默认就是它；用户改过或者关掉了，以用户的为准
        var entries: [String: Any] = [
            Self.cycleWindows: ["enabled": true, "value": ["type": "standard", "parameters": [96, kVK_ANSI_Grave, Int(NSEvent.ModifierFlags.command.rawValue)]] as [String: Any]] as [String: Any]
        ]
        entries.merge(userHotkeys) { _, user in user }
        // 改"切换桌面"的快捷键时系统会多写两条带 Shift 的，它自己并不用；当真的话 Shift+Option+← 就没反应了
        entries["80"] = nil
        entries["82"] = nil
        for (identifier, entry) in entries {
            guard let entry = entry as? [String: Any], (entry["enabled"] as? NSNumber)?.boolValue == true,
                  let value = entry["value"] as? [String: Any], value["type"] as? String == "standard",
                  let parameters = value["parameters"] as? [NSNumber], parameters.count == 3 else { continue }
            let keyCode = parameters[1].uint16Value
            let modifiers = parameters[2].uintValue
            reserve(keyCode, modifiers)
            if identifier == Self.cycleWindows { reserve(keyCode, modifiers | NSEvent.ModifierFlags.shift.rawValue) }
        }
    }

    private static let cycleWindows = "27"

    private static func savedHotkeys() -> [String: Any]? {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let file = library.appendingPathComponent("Preferences/com.apple.symbolichotkeys.plist")
        return NSDictionary(contentsOf: file)?["AppleSymbolicHotKeys"] as? [String: Any]
    }

    private mutating func reserve(_ keyCode: UInt16, _ modifiers: UInt) {
        let required: NSEvent.ModifierFlags = [.control, .command, .option]
        guard modifiers & required.rawValue != 0 else { return }
        reserved.insert(Hotkey(keyCode: keyCode, modifiers: modifiers))
    }

    func contains(_ event: NSEvent) -> Bool {
        contains(keyCode: event.keyCode, modifiers: event.modifierFlags)
    }

    func contains(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        reserved.contains(Hotkey(keyCode: keyCode, modifiers: modifiers.intersection(.deviceIndependentFlagsMask).rawValue))
    }
}
