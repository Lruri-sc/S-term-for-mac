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

    /// - Parameters:
    ///   - size: 内容区多大；nil 就是 80 列 24 行。
    ///   - place: 连标题栏这么大的窗口放在哪儿。
    init(app: AppController, size: NSSize?, place: (NSSize) -> NSRect, makeContent: (TerminalWindowHost) -> TerminalContent) {
        self.app = app
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()

        // 生命周期由 AppController 的窗口表管，不要在 close 时再释放一次
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .fullScreenPrimary
        window.tabbingMode = .disallowed
        window.title = WindowTitle.fallback

        let content = makeContent(self)
        self.content = content
        window.contentView = content.view
        window.initialFirstResponder = content.view
        window.makeFirstResponder(content.view)
        // 一列有多宽、一行有多高，有了内容才知道
        let size = size ?? content.size(columns: 80, rows: 24)
        window.setFrame(place(window.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size), display: true)
        window.delegate = self                                      // 从这里开始，大小再变就是用户改的
        content.start()
    }

    /// 新窗口第一次显示。
    func open(activating: Bool) {
        if activating { show() } else { window.orderFrontRegardless() }
    }

    /// 显示并激活应用。
    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// 正问着要不要关窗的时候不理会：粘贴这样的命令不能越过它落到终端上。
    func perform(_ command: AppCommand) {
        if window.attachedSheet == nil { content?.perform(command) }
    }

    /// 现在关掉这个窗口会结束的程序。
    var runningPrograms: [String] { content?.runningPrograms ?? [] }
    var currentDirectory: String? { content?.currentDirectory }

    /// 结束终端内容（和里面的 shell）；重复调用没有副作用。
    func closeContent() {
        content?.close()
        content = nil
    }

    // MARK: - TerminalWindowHost

    func setTitle(_ title: String) {
        if title != window.title { window.title = title }          // 改一次要花 0.1 毫秒多
    }

    func closeWindow() {
        // 全屏动画放到一半时关窗会留下一个空的桌面空间，等动画完再关
        guard !isChangingFullScreen else {
            closesAfterFullScreenChange = true
            return
        }
        // 正问着要不要关窗，shell 自己退了：不用答了
        if let sheet = window.attachedSheet { window.endSheet(sheet) }
        // 不用 performClose：正问着要不要退出 app 的时候，它不起作用
        window.close()
    }

    func showContextMenu() {
        ContextMenu.popUp(ContextMenu.make(target: contextMenuTarget), in: window)
    }

    func ringBell() {
        app.ringBell()
    }

    func requestAttention() {
        app.requestAttention()
    }

    func openExternal(_ link: String) {
        app.openExternal(link)
    }

    func openFile(_ path: String, line: Int?, column: Int?) {
        app.openFile(path, line: line, column: column)
    }

    // MARK: - NSWindowDelegate

    /// 用户要关窗，还有程序在跑就先问一声。
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let programs = runningPrograms
        guard !programs.isEmpty else { return true }
        let alert = TerminationAlert.closingWindow(programs)
        // 默认是挂着它就不许退出，那样 SIGTERM 和关机也会被它挡住
        alert.window.preventsApplicationTerminationWhenModal = false
        alert.beginSheetModal(for: window) { [weak window] response in
            if response == .alertFirstButtonReturn { window?.close() }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        closeContent()
        app.windowDidClose(self)
    }

    func windowDidEndLiveResize(_ notification: Notification) { rememberSize() }
    /// 双击标题栏放大、贴到屏幕半边，这些不是拖出来的
    func windowDidResize(_ notification: Notification) { if !window.inLiveResize { rememberSize() } }

    private func rememberSize() {
        guard !isChangingFullScreen, !window.styleMask.contains(.fullScreen) else { return }
        app.windowSize = window.contentRect(forFrameRect: window.frame).size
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
