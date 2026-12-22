import AppKit
import QuartzCore

/// 跟着显示器刷新走的节拍。没人要下一帧时停着，不占 CPU。
final class FrameClock {
    private let onFrame: () -> Void
    private var ticker: Ticker?
    private var isRequested = false

    init(onFrame: @escaping () -> Void) {
        self.onFrame = onFrame
    }

    /// 视图进了窗口、或者换了屏幕之后调用
    func attach(to view: NSView) {
        ticker?.invalidate()
        ticker = nil
        guard view.window != nil else { return }
        let tick: () -> Void = { [weak self] in self?.tick() }
        if #available(macOS 14, *) {
            ticker = DisplayLinkTicker(view: view, onTick: tick)
        } else {
            ticker = LegacyTicker(view: view, onTick: tick)
        }
        ticker?.isRunning = isRequested
    }

    func detach() {
        ticker?.invalidate()
        ticker = nil
    }

    /// 下一个刷新周期调用一次 onFrame
    func requestFrame() {
        isRequested = true
        ticker?.isRunning = true
    }

    private func tick() {
        guard isRequested else {
            ticker?.isRunning = false              // 多空转一拍再停：连续输出时不用反复启停
            return
        }
        isRequested = false
        onFrame()
    }
}

private protocol Ticker: AnyObject {
    var isRunning: Bool { get set }
    func invalidate()
}

@available(macOS 14, *)
private final class DisplayLinkTicker: NSObject, Ticker {
    private let onTick: () -> Void
    private var link: CADisplayLink?

    init(view: NSView, onTick: @escaping () -> Void) {
        self.onTick = onTick
        super.init()
        let link = view.displayLink(target: self, selector: #selector(tick))
        link.isPaused = true
        link.add(to: .main, forMode: .common)      // 菜单打开、拖动窗口边框时也要继续刷新
        self.link = link
    }

    var isRunning: Bool {
        get { link?.isPaused == false }
        set { if link?.isPaused == newValue { link?.isPaused = !newValue } }
    }

    func invalidate() {
        link?.invalidate()                          // link 持有 self，不 invalidate 就放不掉
        link = nil
    }

    @objc private func tick() { onTick() }
}

/// macOS 13 没有 NSView.displayLink
final class LegacyTicker: NSObject, Ticker {
    private weak var window: NSWindow?
    private var link: CVDisplayLink?
    private let source: DispatchSourceUserDataAdd

    init(view: NSView, onTick: @escaping () -> Void) {
        window = view.window
        source = DispatchSource.makeUserDataAddSource(queue: .main)
        super.init()
        CVDisplayLinkCreateWithActiveCGDisplays(&link)
        if let screen = window?.screen, let link,
           let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
            CVDisplayLinkSetCurrentCGDisplay(link, number)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(update), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        source.setEventHandler { [weak self] in
            if self?.isTicking == true { onTick() }
        }
        source.activate()
        if let link {
            CVDisplayLinkSetOutputHandler(link) { [source] _, _, _, _, _ in
                source.add(data: 1)
                return kCVReturnSuccess
            }
        }
    }

    var isRunning = false { didSet { update() } }

    var isTicking: Bool { link.map(CVDisplayLinkIsRunning) ?? false }

    /// 完全被遮住或者最小化时停着，露出来再接着走，和 displayLink 的行为一致
    @objc private func update() {
        let runs = isRunning && window?.occlusionState.contains(.visible) == true
        guard let link, runs != isTicking else { return }
        if runs { CVDisplayLinkStart(link) } else { CVDisplayLinkStop(link) }
    }

    func invalidate() {
        isRunning = false
        source.cancel()
        link = nil
    }
}
