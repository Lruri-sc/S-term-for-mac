import AppKit
import InputLogic
import TerminalSurface

/// 窗口内容区：把 AppKit 的事件翻译给 TerminalSurface，把它画好的画面放到图层上。
/// 终端该怎么反应都在 TerminalSurface 里，这里只有和 AppKit 打交道的部分。
final class TerminalView: NSView {
    let surface: TerminalSurface
    let keys = KeyInterpreter()
    private let keyboardLayout = SystemKeyboardLayout()
    private var wheel = WheelTranslator()
    private lazy var clock = FrameClock { [weak self] in self?.renderFrame() }
    private let presenter: FramePresenter
    private var colorSpace = DisplayColorSpace.sRGB
    private var deadlineTimer: Timer?

    private var pointer = NSCursor.iBeam
    private var isPointerHidden = false
    var isShowingContextMenu = false
    /// 上次通知辅助功能时键盘是不是在查找框里
    var wasInFindField = false
    private var pressedKeys: Set<UInt16> = []
    /// 正在处理的拖动事件：从选区里拖出文字时系统要一个事件作起点
    var currentDrag: NSEvent?

    /// 右键菜单由窗口外壳提供
    var showContextMenu: () -> Void = {}

    init(surface: TerminalSurface, frame: NSRect) {
        self.surface = surface
        presenter = FramePresenter { [unowned surface] in surface.paint(on: $0, region: $1) }
        super.init(frame: frame)
        keys.client = self
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.isOpaque = true
        layer?.addSublayer(presenter.layer)
        registerForDraggedTypes(Self.acceptedDropTypes)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(systemColorsChanged), name: NSColor.systemColorsDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(systemFontsChanged), name: NSNotification.Name(kCTFontManagerRegisteredFontsChangedNotification as String), object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("不从 nib 创建") }

    /// 和网页坐标一致：原点在左上角、y 向下
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// 点一下没激活的窗口只是把它激活，不算点在终端里
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    // MARK: 窗口状态

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        let center = NotificationCenter.default
        for name in Self.windowNotifications { center.removeObserver(self, name: name, object: window) }
        if window != nil { clock.detach() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(windowKeyStateChanged), name: NSWindow.didBecomeKeyNotification, object: window)
        center.addObserver(self, selector: #selector(windowKeyStateChanged), name: NSWindow.didResignKeyNotification, object: window)
        center.addObserver(self, selector: #selector(screenChanged), name: NSWindow.didChangeScreenNotification, object: window)
        center.addObserver(self, selector: #selector(screenChanged), name: NSWindow.didChangeScreenProfileNotification, object: window)
        screenChanged()
    }

    private static let windowNotifications: [NSNotification.Name] = [
        NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
        NSWindow.didChangeScreenNotification, NSWindow.didChangeScreenProfileNotification
    ]

    @objc private func windowKeyStateChanged() {
        let isKey = window?.isKeyWindow == true
        if !isKey {
            keys.commitMarkedText()
            pressedKeys.removeAll()
        }
        surface.setFocused(isKey)
    }

    /// 系统设置里换了突出显示颜色
    @objc private func systemColorsChanged() { surface.reloadSelectionColors() }

    /// 装了、卸了字体。通知不一定在主线程上来
    @objc private nonisolated func systemFontsChanged() {
        DispatchQueue.main.async { [weak self] in self?.surface.reloadFonts() }
    }

    @objc private func screenChanged() {
        colorSpace = DisplayColorSpace(window?.screen)
        clock.attach(to: self)
        syncViewport()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncViewport()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        syncViewport()
    }

    /// 拖动窗口边框时在同一个事务里把新尺寸的画面也准备好，内容才不会慢窗口一拍
    private func syncViewport() {
        guard let window, bounds.width > 0, bounds.height > 0 else { return }
        surface.setViewport(width: bounds.width, height: bounds.height, devicePixelRatio: window.backingScaleFactor)
        renderFrame()
    }

    // MARK: 刷新

    func requestFrame() { clock.requestFrame() }

    private func renderFrame() {
        guard let window, bounds.width > 0, bounds.height > 0 else { return }
        let changes = surface.runFrame(at: Self.now)
        let (width, height) = surface.pixelSize
        if !presenter.present(changes, width: width, height: height, scale: window.backingScaleFactor, colorSpace: colorSpace) { requestFrame() }
        scheduleDeadline()
    }

    /// 没有新内容时也可能要再画一帧：光标闪烁、同步输出超时
    private func scheduleDeadline() {
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        guard let deadline = surface.nextDeadline else { return }
        let timer = Timer(timeInterval: max(0, deadline - Self.now), repeats: false) { [weak self] _ in self?.requestFrame() }
        RunLoop.main.add(timer, forMode: .common)
        deadlineTimer = timer
    }

    static var now: Double { ProcessInfo.processInfo.systemUptime }

    /// 窗口要关了：停掉所有会再回调进来的东西
    func shutDown() {
        clock.detach()
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: 指针形状

    func setPointer(_ pointer: TerminalSurface.Pointer) {
        let cursor: NSCursor
        switch pointer {
        case .text: cursor = .iBeam
        case .link: cursor = .pointingHand
        case .arrow: cursor = .arrow
        }
        guard cursor != self.pointer else { return }
        self.pointer = cursor
        window?.invalidateCursorRects(for: self)
        if canChangePointer { cursor.set() }           // 不等鼠标动，立刻换
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: pointer)
    }

    private var canChangePointer: Bool {
        guard let window, window.isKeyWindow, !isPointerHidden, !isShowingContextMenu else { return false }
        return bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    // MARK: 鼠标

    override func mouseDown(with event: NSEvent) { press(.left, event) }
    override func rightMouseDown(with event: NSEvent) { press(.right, event) }
    override func otherMouseDown(with event: NSEvent) { press(event.otherButton, event) }
    override func mouseUp(with event: NSEvent) { release(.left, event) }
    override func rightMouseUp(with event: NSEvent) { release(.right, event) }
    override func otherMouseUp(with event: NSEvent) { release(event.otherButton, event) }
    override func mouseDragged(with event: NSEvent) { move(event, held: .left) }
    override func rightMouseDragged(with event: NSEvent) { move(event, held: .right) }
    override func otherMouseDragged(with event: NSEvent) { move(event, held: event.otherButton) }

    override func mouseMoved(with event: NSEvent) {
        isPointerHidden = false
        if acceptsHover { move(event, held: nil) }
    }

    override func mouseEntered(with event: NSEvent) {
        if acceptsHover { move(event, held: nil) }
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        surface.mouseLeft()
    }

    /// 没激活的窗口不响应鼠标悬停
    private var acceptsHover: Bool { window.map { $0.isMainWindow || $0.isKeyWindow } ?? false }

    private func press(_ button: TerminalSurface.MouseButton, _ event: NSEvent) {
        keys.commitMarkedText()
        let point = location(of: event)
        let modifiers = KeyModifiers(nsEventFlags: event.modifierFlags.rawValue)
        surface.mouseDown(x: point.x, y: point.y, button: button, clickCount: event.clickCount, modifiers: modifiers, at: event.timestamp)
        // 右键菜单在按下时就弹，不等松开；Control + 点击等于右键
        let isContextClick = button == .right || (button == .left && event.modifierFlags.contains(.control))
        if isContextClick, surface.contextMenu(x: point.x, y: point.y, modifiers: modifiers) {
            isShowingContextMenu = true
            showContextMenu()
            isShowingContextMenu = false
        }
    }

    private func release(_ button: TerminalSurface.MouseButton, _ event: NSEvent) {
        let point = location(of: event)
        surface.mouseUp(x: point.x, y: point.y, button: button, clickCount: event.clickCount,
                        modifiers: KeyModifiers(nsEventFlags: event.modifierFlags.rawValue), at: event.timestamp)
    }

    private func move(_ event: NSEvent, held: TerminalSurface.MouseButton?) {
        currentDrag = held == .left ? event : nil
        defer { currentDrag = nil }
        let point = location(of: event)
        surface.mouseMoved(x: point.x, y: point.y, held: held, modifiers: KeyModifiers(nsEventFlags: event.modifierFlags.rawValue), at: event.timestamp)
    }

    private func location(of event: NSEvent) -> NSPoint { convert(event.locationInWindow, from: nil) }

    override func scrollWheel(with event: NSEvent) {
        guard let movement = wheel.movement(of: event) else { return }
        let point = location(of: event)
        surface.wheel(x: point.x, y: point.y, deltaX: movement.deltaX, deltaY: movement.deltaY, scrollsView: !movement.isMostlyHorizontal,
                      continuesGesture: movement.continuesGesture, modifiers: KeyModifiers(nsEventFlags: event.modifierFlags.rawValue), at: event.timestamp)
    }

    /// 三指轻点查词
    override func quickLook(with event: NSEvent) {
        let point = location(of: event)
        guard let word = surface.word(atX: point.x, y: point.y) else { return super.quickLook(with: event) }
        // 浏览器只把字体的名字告诉系统。应用自带的字体（从数据读的，没有文件地址）系统不认识，就用系统字体
        let isInstalled = CTFontCopyAttribute(word.font, kCTFontURLAttribute) != nil
        let font = isInstalled ? word.font as NSFont : .systemFont(ofSize: CTFontGetSize(word.font))
        showDefinition(for: NSAttributedString(string: word.text, attributes: [.font: font]), at: word.baseline)
    }

    // MARK: 键盘

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let window, window.isKeyWindow, window.firstResponder === self, !SystemHotkeys.current.contains(event) else { return false }
        // 地球仪键的组合（表情面板等）是系统加进菜单的，不能先过输入法，否则会先插进一个字符
        if event.modifierFlags.contains(.function), !event.isFunctionKey, NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }

        // 终端先看，它不要的才轮到菜单：正在组字时按 ⌘V 不该触发粘贴
        if handleKeyDown(event) == .unhandled { _ = NSApp.mainMenu?.performKeyEquivalent(with: event) }
        // 没人要也算处理过了。返回 false 的话，AppKit 会把 ⌘. 换成一个 Esc 键再送过来
        return true
    }

    override func keyDown(with event: NSEvent) {
        // 系统占用的快捷键，系统自己没用上时会当普通按键再送一次
        guard !SystemHotkeys.current.contains(event) else { return }
        _ = handleKeyDown(event)
    }

    private func handleKeyDown(_ event: NSEvent) -> KeyInterpreter.Outcome {
        pressedKeys.insert(event.keyCode)
        let outcome = keys.keyDown(event)
        if !event.modifierFlags.contains(.command) {
            NSCursor.setHiddenUntilMouseMoves(true)
            isPointerHidden = true
        }
        return outcome
    }

    override func keyUp(with event: NSEvent) {
        // 在别的窗口按下、到这里才松开的不算
        guard pressedKeys.remove(event.keyCode) != nil else { return }
        deliver(event, kind: .keyUp)
    }

    override func flagsChanged(with event: NSEvent) {
        deliver(event, kind: .flagsChanged)
    }

    private func deliver(_ event: NSEvent, kind: NativeKeyEvent.Kind) {
        guard let key = domEvent(event, kind: kind) else { return }
        if key.phase == .down { _ = surface.keyDown(key) } else { surface.keyUp(key) }
    }

    private func domEvent(_ event: NSEvent, kind: NativeKeyEvent.Kind) -> DOMKeyEvent? {
        DOMKeyEvent(NativeKeyEvent(event, kind: kind), layout: keyboardLayout)
    }
}

extension TerminalView: KeyInterpreterClient {
    func interpret(_ event: NSEvent) {
        if event.isJapaneseModeKey {
            _ = inputContext?.handleEvent(event)
        } else {
            interpretKeyEvents([event])
        }
    }

    func deliverKeyDown(_ event: NSEvent, commands: [Selector]) -> Bool {
        guard let key = domEvent(event, kind: .keyDown) else { return false }
        if surface.keyDown(key) { return true }
        // 查找框里的光标移动、删除这些。一个键可能绑了几条命令，有一条执行不了，后面的就不执行了
        let executed = commands.prefix { surface.perform(editingCommand: NSStringFromSelector($0)) }
        return !executed.isEmpty
    }

    func insertCommitted(_ text: [UInt16]) { surface.insertText(text) }
    func updatePreedit(_ text: [UInt16], selection: Range<Int>) { surface.setMarkedText(text, selectedRange: selection) }
    func clearPreedit() { surface.setMarkedText([], selectedRange: 0..<0) }
    func finishComposition() { surface.finishComposition() }
    func discardInputMethodText() { inputContext?.discardMarkedText() }
}

private extension NSEvent {
    /// 中键，或者侧面的前进 / 后退键
    var otherButton: TerminalSurface.MouseButton { buttonNumber == 2 ? .middle : .other }

    /// 日文键盘上的"英数""かな"：只切换输入法，interpretKeyEvents 不认识它们
    var isJapaneseModeKey: Bool { keyCode == 0x66 || keyCode == 0x68 }

    /// 方向键、F 键这些自己就带 function 标志，不代表按着地球仪键
    var isFunctionKey: Bool {
        guard let scalar = charactersIgnoringModifiers?.unicodeScalars.first else { return false }
        return (0xF700...0xF8FF).contains(scalar.value)
    }
}
