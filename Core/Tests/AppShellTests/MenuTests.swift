import AppKit
import XCTest
@testable import AppShell

@MainActor
final class MenuTests: XCTestCase {
    private var received: [String] = []
    private lazy var target = MenuTarget(
        onCommand: { [unowned self] in received.append($0.rawValue) },
        onNewWindow: { [unowned self] in received.append("new-window") }
    )

    /// 和打包后的原版逐项比过：标题、顺序、快捷键、选择器、隐藏的 Cmd+= 项。
    func testMainMenu() {
        XCTAssertEqual(outline(MainMenu.make(target: target).menu), """
        s-term
          About s-term  orderFrontStandardAboutPanel:
          ---
          Services
          ---
          Hide s-term  ⌘H  hide:
          Hide Others  ⌥⌘H  hideOtherApplications:
          Show All  unhideAllApplications:
          ---
          Quit s-term  ⌘Q  terminate:
        File
          New Window  ⌘N  new-window
          ---
          Close Window  ⌘W  performClose:
        Edit
          Undo  ⌘Z  undo:
          Redo  ⇧⌘Z  redo:
          ---
          Copy  ⌘C  copy
          Paste  ⌘V  paste
          Select All  ⌘A  select-all
          ---
          Find…  ⌘F  find
          Find Next  ⌘G  find-next
          Find Previous  ⇧⌘G  find-prev
          ---
          Clear  ⌘K  clear
        View
          Increase Font Size  ⌘+  font-bigger
          Increase Font Size  ⌘=  font-bigger  (hidden)
          Decrease Font Size  ⌘-  font-smaller
          Default Font Size  ⌘0  font-reset
        Window
          Minimize  ⌘M  performMiniaturize:
          Zoom  performZoom:
          ---
          Bring All to Front  arrangeInFront:
        """)
    }

    func testContextMenu() {
        XCTAssertEqual(outline(ContextMenu.make(target: target)), """
        Copy  copy
        Paste  paste
        Select All  select-all
        ---
        New Window  ⌘N  new-window
        """)
    }

    /// 原版的菜单项从不变灰；只有 Services 的内容由系统管。
    func testItemsAreNeverDisabled() {
        let (menu, services) = MainMenu.make(target: target)
        for submenu in menu.items.compactMap(\.submenu) + [ContextMenu.make(target: target)] {
            XCTAssertFalse(submenu.autoenablesItems, submenu.title)
            XCTAssertTrue(submenu.items.allSatisfy { $0.isEnabled || $0.isSeparatorItem }, submenu.title)
        }
        XCTAssertTrue(services.autoenablesItems)
        XCTAssertTrue(services.supermenu === menu.items[0].submenu)
    }

    /// 不按 Shift 的 Cmd+= 不在菜单里显示，但也要能放大。
    func testHiddenShortcutStillWorks() throws {
        let view = try XCTUnwrap(MainMenu.make(target: target).menu.item(withTitle: "View")?.submenu)
        let hidden = try XCTUnwrap(view.items.first(where: \.isHidden))
        XCTAssertTrue(hidden.allowsKeyEquivalentWhenHidden)
        XCTAssertEqual(hidden.keyEquivalent, "=")
    }

    /// 窗口原点、鼠标（窗口坐标）→ 原版弹出菜单的位置。屏幕 2560×1440，可用区域去掉菜单栏和程序坞。
    func testContextMenuPosition() {
        let measured: [(window: (CGFloat, CGFloat), mouse: (CGFloat, CGFloat), origin: (CGFloat, CGFloat))] = [
            ((880, 420), (400, 300), (400, 300)),
            ((880, 420), (400.5, 299.25), (400.5, 299.25)),
            // 下面放不下
            ((880, 89), (400, 117), (400, 117)),
            ((880, 89), (400, 116), (400, 121)),
            ((880, 89), (400, 50), (400, 121)),
            ((880, 89), (400, 0), (400, 121)),
            // 右边放不下
            ((1760, 420), (642, 300), (642, 300)),
            ((1760, 420), (643, 300), (643, 300)),
            ((1760, 420), (644, 300), (487, 300)),
            ((1760, 420), (700, 300), (543, 300)),
            ((1760, 89), (795, 5), (638, 121)),
            // 窗口有一部分在屏幕外
            ((-400, 420), (100, 300), (100, 300)),
            ((2300, 420), (100, 300), (100, 300))
        ]
        for (window, mouse, origin) in measured {
            XCTAssertEqual(
                ContextMenu.origin(
                    mouse: CGPoint(x: mouse.0, y: mouse.1),
                    menuSize: CGSize(width: 157, height: 117),
                    windowOrigin: CGPoint(x: window.0, y: window.1),
                    visibleFrame: CGRect(x: 0, y: 89, width: 2560, height: 1321)
                ),
                CGPoint(x: origin.0, y: origin.1),
                "窗口 \(window) 鼠标 \(mouse)"
            )
        }
    }

    /// 终端视图的 y 从顶边算，窗口坐标从底边算。
    func testContextMenuOpensAtThePointerInAFlippedView() {
        final class FlippedView: NSView {
            override var isFlipped: Bool { true }
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 568), styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        for (view, expected) in [(FlippedView(), CGPoint(x: 200, y: 80)), (NSView(), CGPoint(x: 200, y: 488))] {
            window.contentView = view
            XCTAssertEqual(ContextMenu.location(of: CGPoint(x: 200, y: 488), in: view), expected)
        }
    }

    /// 一行一项：标题、快捷键、点了之后发出去的命令或选择器。
    private func outline(_ menu: NSMenu, indent: String = "") -> String {
        menu.items.map { item in
            if item.isSeparatorItem { return indent + "---" }
            if let submenu = item.submenu {
                return ([indent + item.title] + (submenu.items.isEmpty ? [] : [outline(submenu, indent: indent + "  ")])).joined(separator: "\n")
            }
            var parts = [indent + item.title]
            if !item.keyEquivalent.isEmpty { parts.append(shortcut(of: item)) }
            parts.append(effect(of: item))
            if item.isHidden { parts.append("(hidden)") }
            return parts.joined(separator: "  ")
        }.joined(separator: "\n")
    }

    private func shortcut(of item: NSMenuItem) -> String {
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let modifiers = symbols.filter { item.keyEquivalentModifierMask.contains($0.0) }.map(\.1).joined()
        return modifiers + item.keyEquivalent.uppercased()
    }

    /// 系统功能要沿响应链找人处理，不能有固定的 target；自定义的真的触发一次。
    private func effect(of item: NSMenuItem) -> String {
        guard let target = item.target as? MenuTarget, let action = item.action else {
            XCTAssertNil(item.target, item.title)
            return item.action.map(NSStringFromSelector) ?? "nil"
        }
        received = []
        _ = target.perform(action, with: item)
        return received.joined(separator: ",")
    }
}
