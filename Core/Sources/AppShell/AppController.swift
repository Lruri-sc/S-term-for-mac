import AppKit
import InputLogic

/// 应用生命周期，以及所有打开着的窗口。
@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    private let options: LaunchOptions
    private let defaults: UserDefaults?
    private let makeContent: MakeContent

    private var windows: [Int: TerminalWindowController] = [:]
    private var order = WindowOrder()
    private var placement = WindowPlacement()
    private var lastWindowID = 0

    /// 菜单栏上的 Window 菜单照原版不列窗口；这个不挂出来，只给系统用：Dock 图标的右键菜单靠它列出各个窗口。
    private let windowList = NSMenu(title: "Window")

    private var bell = BellThrottle()
    private var attention = BellThrottle()
    private var terminationSignals: TerminationSignals?
    /// 用户确认过了，或者是收到信号要退，就不再问
    private var asksBeforeQuitting = true
    private var isAskingToQuit = false
    private lazy var menuTarget = MenuTarget(
        onCommand: { [weak self] in self?.commandTarget?.perform($0) },
        onNewWindow: { [weak self] in self?.openWindow() }
    )

    /// `defaults`：窗口的大小记在哪儿，nil 就不记。
    init(options: LaunchOptions, defaults: UserDefaults?, makeContent: @escaping MakeContent) {
        self.options = options
        self.defaults = defaults
        self.makeContent = makeContent
        super.init()
    }

    // MARK: - 窗口

    /// `directory`：从哪个目录开始。没指定就接着当前窗口的，一个窗口都没有就从家目录开始。
    func openWindow(in directory: String? = nil) {
        let all = orderedWindows
        let anchor = focusedWindow ?? all.last
        let directory = directory ?? anchor?.currentDirectory
        let controller = TerminalWindowController(app: self, size: windowSize, place: { size in
            placement.nextFrame(
                size: size,
                anchor: anchor?.window.frame,
                screens: NSScreen.screens.map(ScreenArea.init),
                focusedScreen: NSScreen.main.map(ScreenArea.init)
            )
        }, makeContent: { [makeContent] in makeContent($0, directory) })
        lastWindowID += 1
        windows[lastWindowID] = controller
        order.insert(lastWindowID)
        controller.open(activating: !options.noActivate)
    }

    /// 用户上次把窗口改成了多大，不算标题栏。新窗口照着开，下次启动也是；没改过就是 nil。
    var windowSize: NSSize? {
        get {
            let size = NSSizeFromString(defaults?.string(forKey: Self.windowSizeKey) ?? "")
            return size.width > 0 && size.height > 0 ? size : nil
        }
        set { defaults?.set(newValue.map(NSStringFromSize), forKey: Self.windowSizeKey) }
    }

    private static let windowSizeKey = "windowSize"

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

    /// 正问着要不要关窗时，接收键盘的是窗口上挂着的那张表单。
    private var focusedWindow: TerminalWindowController? {
        windows.values.first { $0.window.isKeyWindow || $0.window.attachedSheet?.isKeyWindow == true }
    }

    /// 菜单命令发给谁：当前窗口；关于面板在前或窗口都最小化时没有当前窗口，发给列表里的第一个。
    private var commandTarget: TerminalWindowController? {
        focusedWindow ?? orderedWindows.first
    }

    // MARK: - 内容用到的系统功能

    func ringBell() {
        guard bell.shouldRing(at: Date().timeIntervalSince1970 * 1000), !options.noActivate else { return }
        NSSound.beep()
        bounceDockIcon()
    }

    func requestAttention() {
        if attention.shouldRing(at: Date().timeIntervalSince1970 * 1000), !options.noActivate { bounceDockIcon() }
    }

    /// 跳一下。app 在前面时系统会忽略
    private func bounceDockIcon() {
        NSApp.requestUserAttention(.informationalRequest)
    }

    func openExternal(_ link: String) {
        guard let url = ExternalLink.url(for: Array(link.utf16)), !options.noActivate,
              // 没有应用能打开时系统会弹对话框，先问一声
              NSWorkspace.shared.urlForApplication(toOpen: url) != nil else { return }
        NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration())
    }

    func openFile(_ path: String, line: Int?, column: Int?) {
        if !options.noActivate { FileOpener().open(path, line: line, column: column) }
    }

    // MARK: - NSApplicationDelegate

    func applicationWillFinishLaunching(_ notification: Notification) {
        let (menu, services) = MainMenu.make(target: menuTarget)
        NSApp.mainMenu = menu
        NSApp.servicesMenu = services
        NSApp.windowsMenu = windowList
        terminationSignals = TerminationSignals { [weak self] in
            self?.asksBeforeQuitting = false
            NSApp.terminate(nil)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 把文件夹拖到图标上启动的，这时窗口已经开好了
        if windows.isEmpty { openWindow() }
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

    /// 把文件夹拖到 Dock 图标上（或 `open -a`）：在那儿开个窗口。文件不管；不实现这个方法的话，系统会弹框说打不开。
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue { openWindow(in: url.path) }
        }
    }

    /// 还有程序在跑就先问一声。注销、重启、关机时系统已经问过了，再问只会把它们卡住。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard asksBeforeQuitting, !isEndingLoginSession else { return .terminateNow }
        let programs = orderedWindows.flatMap(\.runningPrograms).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if programs.isEmpty { return .terminateNow }
        // 不能就在这里弹：在这个方法里等回答的时候再按一次 Cmd+Q（按住不放也算），系统会不问就退
        if !isAskingToQuit {
            isAskingToQuit = true
            RunLoop.main.perform { [weak self] in MainActor.assumeIsolated { self?.askToQuit(programs) } }
        }
        return .terminateCancel
    }

    private func askToQuit(_ programs: [String]) {
        // 从 Dock 上退出时 app 不在前面，不激活的话提示会被别的窗口挡住
        if !options.noActivate { NSApp.activate(ignoringOtherApps: true) }
        let isConfirmed = TerminationAlert.quitting(programs).runModal() == .alertFirstButtonReturn
        isAskingToQuit = false
        guard isConfirmed else { return }
        asksBeforeQuitting = false
        NSApp.terminate(nil)
    }

    private var isEndingLoginSession: Bool {
        let reason = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.typeCodeValue
        return [kAEReallyLogOut, kAERestart, kAEShutDown].map(OSType.init).contains(reason)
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
