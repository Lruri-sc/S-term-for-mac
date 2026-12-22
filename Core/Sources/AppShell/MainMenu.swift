import AppKit

/// 菜单栏。条目、顺序、快捷键照原版的模板，系统功能的标题用 Electron 写死的英文。
@MainActor
enum MainMenu {
    /// 菜单文字里的应用名。原版取自 package.json 的 name，是小写的；
    /// 菜单栏最左边那个粗体名字由系统按 CFBundleName 显示，不受它影响。
    private static let appName = "s-term"

    /// - Returns: 整个菜单栏，以及其中要登记给系统的 Services 子菜单。
    static func make(target: MenuTarget) -> (menu: NSMenu, services: NSMenu) {
        let services = submenu("Services", [])
        services.autoenablesItems = true
        let menu = NSMenu()
        for section in [
            submenu(appName, [
                item("About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
                .separator(),
                holder(of: services),
                .separator(),
                item("Hide \(appName)", #selector(NSApplication.hide(_:)), key: "h"),
                item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), key: "h", modifiers: [.command, .option]),
                item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
                .separator(),
                item("Quit \(appName)", #selector(NSApplication.terminate(_:)), key: "q")
            ]),
            submenu("File", [
                target.newWindowItem(),
                .separator(),
                item("Close Window", #selector(NSWindow.performClose(_:)), key: "w")
            ]),
            submenu("Edit", [
                item("Undo", Selector(("undo:")), key: "z"),
                item("Redo", Selector(("redo:")), key: "z", modifiers: [.command, .shift]),
                .separator(),
                target.item("Copy", .copy, key: "c"),
                target.item("Paste", .paste, key: "v"),
                target.item("Select All", .selectAll, key: "a"),
                .separator(),
                target.item("Find…", .find, key: "f"),
                target.item("Find Next", .findNext, key: "g"),
                target.item("Find Previous", .findPrevious, key: "g", modifiers: [.command, .shift]),
                .separator(),
                target.item("Clear", .clear, key: "k")
            ]),
            submenu("View", [
                target.item("Increase Font Size", .increaseFontSize, key: "+"),
                hidden(target.item("Increase Font Size", .increaseFontSize, key: "=")),
                target.item("Decrease Font Size", .decreaseFontSize, key: "-"),
                target.item("Default Font Size", .resetFontSize, key: "0")
            ]),
            submenu("Window", [
                item("Minimize", #selector(NSWindow.performMiniaturize(_:)), key: "m"),
                item("Zoom", #selector(NSWindow.performZoom(_:))),
                .separator(),
                item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))
            ])
        ] {
            menu.addItem(holder(of: section))
        }
        return (menu, services)
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        // 原版的菜单项始终可点，没有窗口时也不变灰
        menu.autoenablesItems = false
        items.forEach(menu.addItem)
        return menu
    }

    private static func holder(of submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

    /// 系统功能：不设 target，沿响应链找当前窗口或应用。
    private static func item(_ title: String, _ action: Selector, key: String = "", modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    /// 只留快捷键、不在菜单里显示：不按 Shift 的 Cmd+= 也能放大。
    private static func hidden(_ item: NSMenuItem) -> NSMenuItem {
        item.isHidden = true
        item.allowsKeyEquivalentWhenHidden = true
        return item
    }
}
