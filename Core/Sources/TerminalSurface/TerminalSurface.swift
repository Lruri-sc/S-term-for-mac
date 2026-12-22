import Basics
import CoreGraphics
import Foundation
import InputLogic
import Raster
import RowLayout
import TerminalEngine
import TerminalHost
import TextStack

/// 终端画面：renderer.js 控制器部分的移植。不依赖 AppKit，可以离屏跑。
///
/// 坐标一律是 CSS px、原点在内容区左上角（等于原版的 clientX / clientY）；时间单位秒，单调时钟。
///
/// 这里只放状态和它们之间的接线，各部分在扩展里：一帧怎么跑在 +Frame，键盘和输入法在 +Keyboard，鼠标在 +Mouse，
/// 菜单命令在 +Commands，给窗口层查询的在 +Queries。
public final class TerminalSurface {
    public enum Pointer { case text, link, arrow }
    /// other 是侧面的前进 / 后退键
    public enum MouseButton: Int { case left = 0, middle = 1, right = 2, other = 3 }
    public enum Command: String {
        case copy, paste, selectAll = "select-all", clear
        case fontBigger = "font-bigger", fontSmaller = "font-smaller", fontReset = "font-reset"
        case find, findNext = "find-next", findPrevious = "find-prev"
    }

    public let terminal: Terminal
    public weak var host: TerminalSurfaceHost? {
        didSet { if isFrameRequested { host?.surfaceNeedsFrame(self) } }
    }

    /// 键盘事件不带时间，用它取
    let clock: () -> Double

    // MARK: 组成部分

    let fonts: FontLibrary
    let typesetter: RowTypesetter
    let colors: PageColors
    let rows: RowList
    let container: ScrollContainer
    let find: FindController
    let selection: SelectionController
    let painter: ScenePainter

    // MARK: 状态

    /// 样式和当前的缩放
    var styles: ValidatedStyles
    /// 上次量测用的字号、缩放比、行高；没变就不用重来
    var measured: Measurement?
    /// 选中的底色、装饰线可能伸到行外几个设备像素，见 `overhangOfText`
    var rowOverhang = 0
    /// 上次算网格时容器有多宽
    var measuredWidth = 0
    var backgroundImage: BackgroundImage?

    var queue = FrameQueue()
    var isFrameRequested = false
    /// 最近一帧的时刻
    var frameTime = 0.0
    /// 窗口的新尺寸，下一帧生效
    var nextViewport: Viewport?
    var synchronizedOutput = SynchronizedOutput()
    /// 视口是不是贴着底。只在真的发生滚动时更新：窗口缩小、内容变长都不产生滚动事件，这个状态就不会被冲掉
    var isPinned = true
    var smoothScroll: SmoothScroll?
    var paddingExtension: PaddingExtension?

    /// 光标形状（DECSCUSR）
    var cursorShape = CursorShape.block
    var cursorBlinks = true
    /// 画着光标或预编辑文字的那一行
    var cursorRow: Row?
    /// 光标从什么时候开始闪；每次重绘都从亮开始重新算
    var cursorBlink: Blink?
    /// 查找框的插入点，动一下就从亮开始重新闪
    var caretBlink: Blink?
    var caretEdits = 0
    /// 上次告诉窗口的插入点位置
    var reportedCaret = CGRect.null

    /// 输入法的预编辑文字（拼音还没选字的那一段）
    var preedit: [UInt16] = []
    var isComposing = false
    /// 隐藏输入框跟着光标走，输入法候选框贴着它弹。CSS px
    var inputAnchor = CGPoint(x: Viewport.horizontalPadding, y: Viewport.verticalPadding)

    var mouse = MouseReporter()
    var wheelFilter = InertialWheelFilter()
    var wheelTarget: WheelTarget?
    /// 正拖着查找框里选中的字
    var isDraggingFieldText = false
    /// 指针最后在哪；离开窗口后是 nil
    var pointerLocation: CGPoint?
    var clickTarget: ClickTarget?
    var hoveredLink: HoveredLink?
    var pointer = Pointer.text

    var isFocused = false
    var title = WindowTitle.fallback

    /// 单元测试用：光标一直亮着，查找框的插入点不画，画面才能和原版的截图比
    @_spi(Inspection) public var isBlinkingPaused = false

    var scene: Scene?
    /// 字体、颜色每换一次加一
    var styleGeneration = 0

    // MARK: 启动

    /// settings 是已经读好、校验好的配置；fontsDirectory 是随包字体目录。
    /// 引擎从 80×30 开始，第一帧按窗口的实际大小改
    public init(settings: Settings, fontsDirectory: URL, width: Double, height: Double, devicePixelRatio: Double, host: TerminalSurfaceHost?,
                loadImage: BackgroundImageLoader.Load = BackgroundImageLoader.load, clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.host = host
        self.clock = clock
        styles = ValidatedStyles(settings)
        colors = PageColors(styles, window: HexColor.parse(settings.backgroundColor) ?? .white)
        terminal = Terminal(cols: 80, rows: 30, scrollback: settings.scrollback)

        fonts = Self.fonts(in: fontsDirectory)
        typesetter = RowTypesetter(fonts: fonts)
        typesetter.textColor = styles.textColor
        typesetter.pageColor = styles.inverseTextColor
        typesetter.builder.palette = Palette(settings.palette?.map(\.rgb))
        rows = RowList(typesetter: typesetter)
        container = ScrollContainer(rows: rows, viewport: Viewport(width: width, height: height, scale: devicePixelRatio))
        find = FindController(container: container, typesetter: typesetter)
        selection = SelectionController(container: container, find: find)
        painter = ScenePainter(typesetter: typesetter)

        rows.onTextChanged = { [unowned find] in find.rowsChanged() }
        selection.willMoveFocus = { [unowned self] in finishComposition() }
        connectTerminal()
        measureFont()
        requestRender()
        schedule(.resize)
        if let path = settings.backgroundImage, !path.isEmpty {
            loadImage(path) { [weak self] image in
                guard let self else { return }
                self.backgroundImage = BackgroundImage(image, devicePixelRatio: self.container.viewport.scale)
                self.requestFrame()
            }
        }
    }

    /// 字形、字体匹配的缓存都在字体库里，几个窗口共用一份
    private static var sharedFonts: (directory: URL, library: FontLibrary)?
    private static func fonts(in directory: URL) -> FontLibrary {
        if let sharedFonts, sharedFonts.directory == directory { return sharedFonts.library }
        let library = FontLibrary(bundledFonts: directory)
        sharedFonts = (directory, library)
        return library
    }

    private func connectTerminal() {
        // 引擎自己会回答 DA / CPR / DSR / DECRQM 这类查询，应答必须送回程序，不然它会一直等到超时
        terminal.onData = { [unowned self] in reply($0) }
        TerminalQueries(
            foreground: { [unowned self] in styles.textColorSpec },
            background: { [unowned self] in styles.backgroundColorSpec },
            palette: { [unowned self] in typesetter.builder.palette },
            reply: { [unowned self] in reply($0) },
            cursorStyleChanged: { [unowned self] shape, blinks in
                (cursorShape, cursorBlinks) = (shape, blinks)
                requestRender()
            },
            mouseEncodingChanged: { [unowned self] in mouse.usesSGREncoding = $0 }
        ).install(on: terminal.parser)

        terminal.onNormalTrim = { [unowned self] in rows.noteTrim($0) }
        terminal.onNormalBufferReplaced = { [unowned self] in terminalWasReset() }
        terminal.onTitleChange = { [unowned self] in setTitle(WindowTitle.displayed(for: Array($0.utf16))) }
        terminal.onBell = { [unowned self] in self.host?.surfaceRingBell(self) }
        terminal.onWriteParsed = { [unowned self] in requestRender() }
        terminal.onScroll = { [unowned self] _ in requestRender() }
        terminal.onCursorMove = { [unowned self] in requestRender() }
    }

    /// 硬重置（RIS）换掉了整个普通缓冲区。必须当场清理：同一块输出后面还可能设置新的模式
    private func terminalWasReset() {
        rows.invalidateAll(keepingCache: true)
        (cursorShape, cursorBlinks) = (.block, true)
        mouse.reset()
        synchronizedOutput.reset()
        requestRender()
    }

    private func setTitle(_ title: String) {
        guard title != self.title else { return }
        self.title = title
        host?.surface(self, setTitle: title)
    }

    // MARK: 发给程序

    /// 自动应答、焦点上报：不是用户敲的，不动视口
    func reply(_ text: String) { send(Array(text.utf16), fromUser: false) }

    func send(_ text: [UInt16], fromUser: Bool) {
        guard !text.isEmpty else { return }
        host?.surface(self, send: text, fromUser: fromUser)
    }

    // MARK: 数据进来

    /// PTY 输出（已按 UTF-8 流式解码）。解析在调用里同步完成，画面更新排到下一帧
    public func feed(_ codepoints: UnsafeBufferPointer<UInt32>) { terminal.write(utf32: codepoints) }
    public func feed(_ text: String) { terminal.write(text) }

    // MARK: 窗口

    /// 内容区尺寸或缩放比变了
    public func setViewport(width: Double, height: Double, devicePixelRatio: Double) {
        nextViewport = Viewport(width: width, height: height, scale: devicePixelRatio)
        requestFrame()
    }

    /// 窗口得到 / 失去焦点：决定选区颜色，开了焦点上报的程序要通知它
    public func setFocused(_ focused: Bool) {
        guard focused != isFocused else { return }
        isFocused = focused
        if focused {
            // 有选区就别动焦点，不然切到别的窗口再回来选中的内容就没了。焦点不在输入框里也照样能打字
            if selection.focus != .findField, selection.isCollapsed { selection.focusTerminal() }
            if terminal.modes.sendFocusMode { reply("\u{1B}[I") }
        } else {
            if terminal.modes.sendFocusMode { reply("\u{1B}[O") }
            hover(nil)
        }
        requestFrame()
    }

    /// 选中文字的颜色跟着系统设置走，用户改了强调色之后重新取一次
    public func reloadSelectionColors() { setSelectionColors(.system()) }

    public func setSelectionColors(_ colors: SelectionColors) {
        guard colors != typesetter.selectionColors else { return }
        typesetter.selectionColors = colors
        styleGeneration += 1
        requestFrame()
    }
}
