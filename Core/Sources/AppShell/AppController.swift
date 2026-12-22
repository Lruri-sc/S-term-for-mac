import AppKit
import InputLogic

/// 应用生命周期，以及所有打开着的窗口。
@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private let options: LaunchOptions
    private let makeContent: (TerminalWindowHost) -> TerminalContent

    private var windows: [Int: TerminalWindowController] = [:]
    private var order = WindowOrder()
    private var placement = WindowPlacement()
    private var lastWindowID = 0

    /// 菜单栏上的 Window 菜单照原版不列窗口；这个不挂出来，只给系统用：Dock 图标的右键菜单靠它列出各个窗口。
    private let windowList = NSMenu(title: "Window")

    private var bell = BellThrottle()
    private var terminationSignals: TerminationSignals?
    private lazy var menuTarget = MenuTarget(
        onCommand: { [weak self] in self?.commandTarget?.perform($0) },
        onNewWindow: { [weak self] in self?.openWindow() }
    )

    init(options: LaunchOptions, makeContent: @escaping (TerminalWindowHost) -> TerminalContent) {
        self.options = options
        self.makeContent = makeContent
        super.init()
    }

    // MARK: - 窗口

    func openWindow() {
        let all = orderedWindows
        let anchor = focusedWindow ?? all.last
        let frame = placement.nextFrame(
            anchor: anchor?.window.frame,
            screens: NSScreen.screens.map(ScreenArea.init),
            focusedScreen: NSScreen.main.map(ScreenArea.init)
        )
        let controller = TerminalWindowController(app: self, frame: frame, makeContent: makeContent)
        lastWindowID += 1
        windows[lastWindowID] = controller
        order.insert(lastWindowID)
        controller.open(activating: !options.noActivate)
    }

    func windowDidClose(_ controller: TerminalWindowController) {
        guard let id = windows.first(where: { $0.value === controller })?.key else { return }
        windows[id] = nil
        order.remove(id)
        // 这时还在窗口自己的 close 里面，右键菜单开着时外面还有一层事件处理；
        // 留到主循环回到默认模式、这些调用都返回之后再释放
        RunLoop.main.perform(inModes: [.default]) { withExtendedLifetime(controller) {} }
    }

    private var orderedWindows: [TerminalWindowController] {
        order.ids.compactMap { windows[$0] }
    }

    private var focusedWindow: TerminalWindowController? {
        windows.values.first { $0.window.isKeyWindow }
    }

    /// 菜单命令发给谁：当前窗口；关于面板在前或窗口都最小化时没有当前窗口，发给列表里的第一个。
    private var commandTarget: TerminalWindowController? {
        focusedWindow ?? orderedWindows.first
    }

    // MARK: - 内容用到的系统功能

    func ringBell() {
        guard bell.shouldRing(at: Date().timeIntervalSince1970 * 1000), !options.noActivate else { return }
        NSSound.beep()
    }

    func openExternal(_ link: String) {
        guard let url = ExternalLink.url(for: Array(link.utf16)), !options.noActivate,
              // 没有应用能打开时系统会弹对话框，先问一声
              NSWorkspace.shared.urlForApplication(toOpen: url) != nil else { return }
        NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: - NSApplicationDelegate

    func applicationWillFinishLaunching(_ notification: Notification) {
        let (menu, services) = MainMenu.make(target: menuTarget)
        NSApp.mainMenu = menu
        NSApp.servicesMenu = services
        NSApp.windowsMenu = windowList
        terminationSignals = TerminationSignals { NSApp.terminate(nil) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        openWindow()
    }

    /// 点 Dock 图标：没有窗口就新开一个，窗口都藏着就拿一个出来。有窗口可见时系统自己会把刚才用的提到前面。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if windows.isEmpty {
            openWindow()
        } else if !hasVisibleWindows {
            commandTarget?.show()
        }
        return hasVisibleWindows
    }

    /// 把文件拖到 Dock 图标上（或 `open -a`）时什么都不做。不实现这个方法的话，系统会弹框说打不开。
    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        orderedWindows.forEach { $0.closeContent() }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }
}

private extension ScreenArea {
    init(_ screen: NSScreen) {
        self.init(frame: screen.frame, visibleFrame: screen.visibleFrame)
    }
}
