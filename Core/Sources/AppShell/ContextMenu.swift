import AppKit

/// 终端里的右键菜单。
@MainActor
enum ContextMenu {
    static func make(target: MenuTarget) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in [
            target.item("Copy", .copy),
            target.item("Paste", .paste),
            target.item("Select All", .selectAll),
            .separator(),
            target.newWindowItem()
        ] {
            menu.addItem(item)
        }
        return menu
    }

    /// 在鼠标处弹出，菜单收起后返回。
    static func popUp(_ menu: NSMenu, in window: NSWindow) {
        guard let view = window.contentView else { return }
        let origin = origin(
            mouse: window.mouseLocationOutsideOfEventStream,
            menuSize: menu.size,
            windowOrigin: window.frame.origin,
            visibleFrame: window.screen?.visibleFrame ?? .zero
        )
        menu.popUp(positioning: nil, at: location(of: origin, in: view), in: view)
    }

    /// 系统按视图自己的坐标系理解弹出位置，而终端视图是上下翻转的：y 从顶边算。
    static func location(of origin: CGPoint, in view: NSView) -> CGPoint {
        view.convert(origin, from: nil)
    }

    /// 菜单左上角的位置（窗口坐标）。
    ///
    /// 位置规则照 Electron：下面放不下就往上挪到离底边 4 点，右边放不下就翻到鼠标左边。
    /// 交给系统自己挪的话位置和原版不同。
    static func origin(mouse: CGPoint, menuSize: CGSize, windowOrigin: CGPoint, visibleFrame: CGRect) -> CGPoint {
        var origin = mouse
        let roomBelow = windowOrigin.y + mouse.y - menuSize.height - visibleFrame.minY
        if roomBelow < 0 { origin.y += 4 - roomBelow }
        if windowOrigin.x + mouse.x + menuSize.width > visibleFrame.maxX { origin.x -= menuSize.width }
        return origin
    }
}
