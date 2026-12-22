import AppKit
import InputLogic

/// 一个终端窗口：窗口本身、标题、右键菜单、关窗。
@MainActor
final class TerminalWindowController: NSObject, NSWindowDelegate, TerminalWindowHost {
    let window: NSWindow
    private unowned let app: AppController
    private var content: TerminalContent?
    private lazy var contextMenuTarget = MenuTarget(
        onCommand: { [weak self] in self?.perform($0) },
        onNewWindow: { [weak self] in self?.app.openWindow() }
    )

    private var isChangingFullScreen = false
    private var closesAfterFullScreenChange = false

    init(app: AppController, frame: NSRect, makeContent: (TerminalWindowHost) -> TerminalContent) {
        self.app = app
        let styleMask: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        window = NSWindow(
            contentRect: NSWindow.contentRect(forFrameRect: frame, styleMask: styleMask),
            styleMask: styleMask,
            backing: .buffered,
            defer: false
        )
        super.init()

        // 生命周期由 AppController 的窗口表管，不要在 close 时再释放一次
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .fullScreenPrimary
        window.tabbingMode = .disallowed
        window.title = WindowTitle.fallback
        window.delegate = self

        let content = makeContent(self)
        self.content = content
        window.contentView = content.view
        window.initialFirstResponder = content.view
        window.makeFirstResponder(content.view)
        window.setFrame(frame, display: true)
        content.start()
    }

    /// 新窗口第一次显示。
    func open(activating: Bool) {
        // 原版的窗口先以小写的应用名显示，页面加载完才换成 S-term。眼睛来不及看见，
        // 但系统是按标题把它插进窗口列表的，所以 Dock 图标的右键菜单里新窗口排在前面
        window.title = "s-term"
        if activating { show() } else { window.orderFrontRegardless() }
        window.title = WindowTitle.fallback
    }

    /// 显示并激活应用。
    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func perform(_ command: AppCommand) {
        content?.perform(command)
    }

    /// 结束终端内容（和里面的 shell）；重复调用没有副作用。
    func closeContent() {
        content?.close()
        content = nil
    }

    // MARK: - TerminalWindowHost

    func setTitle(_ title: String) {
        window.title = title
    }

    func closeWindow() {
        // 全屏动画放到一半时关窗会留下一个空的桌面空间，等动画完再关
        guard !isChangingFullScreen else {
            closesAfterFullScreenChange = true
            return
        }
        window.performClose(nil)
    }

    func showContextMenu() {
        ContextMenu.popUp(ContextMenu.make(target: contextMenuTarget), in: window)
    }

    func ringBell() {
        app.ringBell()
    }

    func openExternal(_ link: String) {
        app.openExternal(link)
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        closeContent()
        app.windowDidClose(self)
    }

    func windowWillEnterFullScreen(_ notification: Notification) { isChangingFullScreen = true }
    func windowDidEnterFullScreen(_ notification: Notification) { fullScreenChangeEnded() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { fullScreenChangeEnded() }
    func windowWillExitFullScreen(_ notification: Notification) { isChangingFullScreen = true }
    func windowDidExitFullScreen(_ notification: Notification) { fullScreenChangeEnded() }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { fullScreenChangeEnded() }

    private func fullScreenChangeEnded() {
        isChangingFullScreen = false
        if closesAfterFullScreenChange { closeWindow() }
    }
}
