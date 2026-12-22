import AppKit

/// 自定义菜单项的 target。菜单项不持有它，谁用谁负责留着。
@MainActor
final class MenuTarget: NSObject {
    private let onCommand: (AppCommand) -> Void
    private let onNewWindow: () -> Void

    init(onCommand: @escaping (AppCommand) -> Void, onNewWindow: @escaping () -> Void) {
        self.onCommand = onCommand
        self.onNewWindow = onNewWindow
    }

    func item(_ title: String, _ command: AppCommand, key: String = "", modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(sendCommand(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.representedObject = command
        item.target = self
        return item
    }

    func newWindowItem() -> NSMenuItem {
        let item = NSMenuItem(title: "New Window", action: #selector(openNewWindow(_:)), keyEquivalent: "n")
        item.target = self
        return item
    }

    @objc private func sendCommand(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? AppCommand else { return }
        onCommand(command)
    }

    @objc private func openNewWindow(_ sender: NSMenuItem) {
        onNewWindow()
    }
}
