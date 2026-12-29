import CoreGraphics
import Foundation
import InputLogic
import Raster
import RowLayout
import TerminalHost
@_spi(Inspection) @testable import TerminalSurface

/// 没有窗口的一个终端：时钟是假的，外界只做记录。画布和 app 里一样只重画变了的部分
final class Stage: TerminalSurfaceHost {
    private(set) var surface: TerminalSurface!
    private(set) var canvas = Canvas(width: 0, height: 0)
    private(set) var now = 1000.0
    /// 每看一次钟走多少秒：给按时间分批干的活用
    var clockStep = 0.0
    private var needsFrame = false
    private static let frameInterval = 1.0 / 60

    /// 发给程序的东西
    private(set) var sent = ""
    /// 打开过的网址和文件；文件后面跟着行号、列号
    private(set) var opened: [String] = []
    /// 磁盘上有的文件
    var files: Set<String> = []
    private(set) var copied: [String] = []
    private(set) var dragged: [(text: String, frame: CGRect)] = []
    private(set) var titles: [String] = []
    private(set) var bellCount = 0
    private(set) var attentionCount = 0
    private(set) var gridSize = (cols: 0, rows: 0)
    private(set) var pointer = TerminalSurface.Pointer.text
    private(set) var dismissedNotices = 0
    var clipboard: String?

    /// 内容区默认 800×568，也就是 800×600 的窗口去掉标题栏
    init(_ settings: Settings = Stage.settings, width: Double = 800, height: Double = 568, scale: Double = 2, loadImage: @escaping BackgroundImageLoader.Load = BackgroundImageLoader.load) {
        surface = TerminalSurface(settings: settings, fontsDirectory: Self.fontsDirectory, width: width, height: height, devicePixelRatio: scale, host: self,
                                  loadImage: loadImage, clock: { [unowned self] in
            now += clockStep
            return now
        })
        surface.isBlinkingPaused = true
        surface.setFocused(true)
        settle()
    }

    static var settings: Settings {
        var settings = Settings()
        settings.fontFamily = "\"Dudu Calligraphy\", \"Faraco Hand\", FZMiaoWu"
        return settings
    }

    private static let fontsDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../S-term/Resources/Fonts").standardizedFileURL

    var inspector: Inspector { surface.inspector }

    // MARK: 时间和画面

    /// 过去一段时间，该跑的帧照跑
    func wait(_ seconds: Double) {
        let end = now + seconds
        while now + Self.frameInterval < end { frame() }
        now = end
    }

    /// 等到没有事情要做
    func settle() {
        frame()
        frame()
        for _ in 0..<10_000 where !inspector.isSettled { frame() }
    }

    func frame() {
        now += Self.frameInterval
        guard needsFrame || surface.nextDeadline.map({ $0 <= now }) ?? false else { return }
        needsFrame = false
        let changes = surface.runFrame(at: now), size = surface.pixelSize
        if canvas.width != size.width || canvas.height != size.height {
            canvas = Canvas(width: size.width, height: size.height)
            surface.paint(on: canvas, region: canvas.bounds)
        } else {
            for change in changes { surface.paint(on: canvas, region: change) }
        }
    }

    /// 换上改过的配置
    func apply(_ change: (inout Settings) -> Void) {
        var settings = surface.settings
        change(&settings)
        surface.apply(settings)
        settle()
    }

    /// 从头画一遍，和一点点补出来的比；不一样说明有地方该重画没重画
    var hasStalePixels: Bool {
        let fresh = Canvas(width: canvas.width, height: canvas.height)
        surface.paint(on: fresh, region: fresh.bounds)
        return memcmp(fresh.memory, canvas.memory, canvas.bytesPerRow * canvas.height) != 0
    }

    func resize(width: Double = 800, height: Double = 568, scale: Double = 2) {
        surface.setViewport(width: width, height: height, devicePixelRatio: scale)
        settle()
    }

    // MARK: 程序输出

    func write(_ text: String) {
        surface.feed(text)
        settle()
    }

    // MARK: 键盘和输入法

    /// 敲一串字
    func type(_ text: String) {
        for character in text { press(.character(character.unicodeScalars.first!)) }
    }

    /// 和窗口层一样：先问要不要这个键，不要的话执行系统按键绑定给的命令，或者把字打出来
    func press(_ key: DOMKey, _ modifiers: KeyModifiers = [], commands: String...) {
        if !surface.keyDown(DOMKeyEvent(key: key, code: "", modifiers: modifiers)) {
            _ = commands.prefix { surface.perform(editingCommand: $0) }
            if commands.isEmpty, case .character(let scalar) = key, modifiers.isDisjoint(with: [.command, .control]) { surface.insertText(Array(String(scalar).utf16)) }
        }
        surface.keyUp(DOMKeyEvent(phase: .up, key: key, code: "", modifiers: modifiers))
        settle()
    }

    /// 输入法正在组的字；传空串是取消
    func compose(_ text: String) {
        surface.setMarkedText(Array(text.utf16), selectedRange: text.utf16.count..<text.utf16.count)
        settle()
    }

    /// 输入法选好了字
    func commit(_ text: String) {
        surface.insertText(Array(text.utf16))
        settle()
    }

    func perform(_ command: TerminalSurface.Command) {
        surface.perform(command)
        settle()
    }

    /// 取走到现在为止发给程序的东西
    func takeSent() -> String {
        defer { sent = "" }
        return sent
    }

    // MARK: 鼠标

    func press(at point: CGPoint, _ button: TerminalSurface.MouseButton = .left, clicks: Int = 1, _ modifiers: KeyModifiers = []) {
        surface.mouseDown(x: point.x, y: point.y, button: button, clickCount: clicks, modifiers: modifiers, at: now)
        settle()
    }

    func move(to point: CGPoint, held: TerminalSurface.MouseButton? = nil, _ modifiers: KeyModifiers = []) {
        surface.mouseMoved(x: point.x, y: point.y, held: held, modifiers: modifiers, at: now)
        settle()
    }

    func release(at point: CGPoint, _ button: TerminalSurface.MouseButton = .left, clicks: Int = 1, _ modifiers: KeyModifiers = []) {
        surface.mouseUp(x: point.x, y: point.y, button: button, clickCount: clicks, modifiers: modifiers, at: now)
        settle()
    }

    /// 连着点几下；两次点击之间隔得够久，不会和上一次的连成双击
    func click(at point: CGPoint, clicks: Int = 1, _ modifiers: KeyModifiers = []) {
        for count in 1...clicks {
            press(at: point, clicks: count, modifiers)
            release(at: point, clicks: count, modifiers)
        }
    }

    func drag(from start: CGPoint, to end: CGPoint) {
        press(at: start)
        move(to: CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2), held: .left)
        move(to: end, held: .left)
        release(at: end)
    }

    /// 向下为正。`isMomentum`：接着上一个事件
    func wheel(_ deltaY: Double, at point: CGPoint = CGPoint(x: 200, y: 200), isMomentum: Bool = false, _ modifiers: KeyModifiers = []) {
        surface.wheel(x: point.x, y: point.y, deltaX: 0, deltaY: deltaY, scrollsView: true, continuesGesture: isMomentum, modifiers: modifiers, at: now)
        frame()
    }

    // MARK: 看结果

    /// 视口里每一行的文字，行尾空白去掉
    var visibleLines: [String] { inspector.rows(margin: 0).map { text(of: $0) } }
    /// 所有行的文字，包括回滚区
    var allLines: [String] { inspector.rows(margin: .greatestFiniteMagnitude).map { text(of: $0) } }

    func text(of row: Inspector.RowState) -> String {
        String(decoding: row.box.text, as: UTF16.self).replacingOccurrences(of: "\u{A0}", with: " ").replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
    }

    /// 屏幕上最靠上的那处 `text`，它第几个字的正中间
    func point(of text: String, character: Int = 0) -> CGPoint? {
        for row in inspector.rows(margin: 0) {
            let units = String(decoding: row.box.text, as: UTF16.self) as NSString, found = units.range(of: text)
            guard found.location != NSNotFound, let rect = row.box.boundingRect(found.location + character..<found.location + character + 1) else { continue }
            return CGPoint(x: row.frame.minX + rect.midX, y: row.frame.minY + rect.midY)
        }
        return nil
    }

    var gapToBottom: Double { Double(inspector.scrollHeight - inspector.clientSize.height) - inspector.scrollTop }
    /// 光标或预编辑文字在它那一行里的横坐标
    var cursorX: CGFloat? { inspector.cursorRow.flatMap { $0.box.cursorRect ?? $0.box.preeditRect }?.minX }

    // MARK: 外界

    func surface(_ surface: TerminalSurface, send text: [UInt16], fromUser: Bool) { sent += String(decoding: text, as: UTF16.self) }
    func surface(_ surface: TerminalSurface, sendLegacyMouse report: [UInt16]) { sent += String(decoding: report, as: UTF16.self) }
    func surface(_ surface: TerminalSurface, resizePTYTo cols: Int, rows: Int) { gridSize = (cols, rows) }
    func surfaceNeedsFrame(_ surface: TerminalSurface) { needsFrame = true }
    func surface(_ surface: TerminalSurface, setTitle title: String) { titles.append(title) }
    func surface(_ surface: TerminalSurface, openLink url: String) { opened.append(url) }
    func surface(_ surface: TerminalSurface, existingFileAmong candidates: [FileReference]) -> Int? { candidates.firstIndex { files.contains($0.path) } }
    func surface(_ surface: TerminalSurface, openFile file: FileReference) {
        opened.append(([file.path] + [file.line, file.column].compactMap { $0.map(String.init) }).joined(separator: ":"))
    }
    func surface(_ surface: TerminalSurface, setPointer pointer: TerminalSurface.Pointer) { self.pointer = pointer }
    func surfaceRingBell(_ surface: TerminalSurface) { bellCount += 1 }
    func surfaceNeedsAttention(_ surface: TerminalSurface) { attentionCount += 1 }
    func surfaceReadClipboard(_ surface: TerminalSurface) -> String? { clipboard }
    func surface(_ surface: TerminalSurface, writeClipboard text: String) { copied.append(text) }
    func surfaceTextInputChanged(_ surface: TerminalSurface) {}
    func surfaceFinishedComposition(_ surface: TerminalSurface) {}
    func surfaceNoticeDismissed(_ surface: TerminalSurface) { dismissedNotices += 1 }
    func surface(_ surface: TerminalSurface, dragOut text: String, image: CGImage, frame: CGRect) { dragged.append((text, frame)) }
}
