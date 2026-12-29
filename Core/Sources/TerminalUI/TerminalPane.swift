import AppKit
import AppShell
import Combine
import InputLogic
import TerminalHost
import TerminalSurface

/// 一个窗口里的终端：把配置、画面、视图和 shell 接在一起。
@MainActor
public final class TerminalPane: TerminalContent {
    private weak var window: TerminalWindowHost?
    private let surface: TerminalSurface
    private let terminalView: TerminalView
    private let shell: ShellSession
    private let files = FileLookup()
    private var title = WindowTitle()
    private var commands = CommandTimer()
    private var settingsChanges: AnyCancellable?

    public var view: NSView { terminalView }

    /// - Parameters:
    ///   - directory: shell 从哪个目录开始，nil 是家目录
    ///   - fontsDirectory: 随包字体和 fonts.json 所在的目录
    public init(window: TerminalWindowHost, directory: String?, fontsDirectory: URL, appVersion: String) {
        self.window = window
        let live = LiveSettings.shared
        live.refresh()
        // 尺寸先随便给一个，视图放进窗口时会按实际大小重排
        surface = TerminalSurface(settings: live.state.settings, fontsDirectory: fontsDirectory, width: 800, height: 600,
                                  devicePixelRatio: Double(NSScreen.main?.backingScaleFactor ?? 2), host: nil, loadImage: BackgroundPicture.load)
        terminalView = TerminalView(surface: surface, frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        shell = ShellSession(appVersion: appVersion, directory: directory)

        surface.host = self
        terminalView.showContextMenu = { [weak window] in window?.showContextMenu() }
        shell.onOutput = { [weak self] output in output.withUnsafeBufferPointer { self?.surface.feed($0) } }
        shell.onClose = { [weak window] in window?.closeWindow() }
        shell.onForeground = { [weak self] in self?.foregroundChecked($0) }
        settingsChanges = live.$state.sink { [weak self] in self?.adopt($0) }
    }

    /// 配置文件改过了
    private func adopt(_ state: LiveSettings.State) {
        surface.apply(state.settings)
        surface.notice = state.notice
    }

    public func size(columns: Int, rows: Int) -> NSSize { surface.size(columns: columns, rows: rows) }

    public func start() {
        shell.start(columns: surface.terminal.cols, rows: surface.terminal.rows)
        window?.setTitle(WindowTitle.describing(in: shell.currentDirectory, home: HostUser.homeDirectory))
    }

    private func foregroundChecked(_ job: ForegroundJob) {
        window?.setTitle(title.text(job: job.group, shell: job.shell, program: job.program, directory: shell.currentDirectory, home: HostUser.homeDirectory))
        if commands.look(isRunning: job.group != job.shell, at: TerminalView.now) { window?.requestAttention() }
    }

    public var runningPrograms: [String] { shell.runningPrograms }
    public var currentDirectory: String? { shell.currentDirectory }

    public func perform(_ command: AppCommand) {
        surface.perform(TerminalSurface.Command(command))
    }

    public func close() {
        settingsChanges = nil
        shell.end()
        terminalView.shutDown()
    }
}

extension TerminalPane: @preconcurrency TerminalSurfaceHost {
    public func surface(_ surface: TerminalSurface, send text: [UInt16], fromUser: Bool) {
        send(.text(text), fromUser: fromUser)
    }

    public func surface(_ surface: TerminalSurface, sendLegacyMouse report: [UInt16]) {
        send(.legacyMouse(report), fromUser: false)
    }

    private func send(_ input: PTYInput, fromUser: Bool) {
        if let bytes = input.bytes { shell.send(bytes, fromUser: fromUser) }
    }

    public func surface(_ surface: TerminalSurface, resizePTYTo cols: Int, rows: Int) {
        guard let size = PTYSize.clamped(columns: Double(cols), rows: Double(rows)) else { return }
        shell.resize(columns: size.columns, rows: size.rows)
    }

    /// 先记下，马上就会去看前台是谁，那时一起写上去
    public func surface(_ surface: TerminalSurface, setTitle title: String) { self.title.rename(to: title) }

    public func surfaceNeedsFrame(_ surface: TerminalSurface) { terminalView.requestFrame() }
    public func surface(_ surface: TerminalSurface, openLink url: String) { window?.openExternal(url) }

    public func surface(_ surface: TerminalSurface, existingFileAmong candidates: [FileReference]) -> Int? {
        files.firstExisting(candidates.map(\.path), in: shell.currentDirectory)
    }

    public func surface(_ surface: TerminalSurface, openFile file: FileReference) {
        guard let path = FileLookup.absolute(file.path, in: shell.currentDirectory) else { return }
        window?.openFile(path, line: file.line, column: file.column)
    }

    public func surface(_ surface: TerminalSurface, setPointer pointer: TerminalSurface.Pointer) { terminalView.setPointer(pointer) }
    public func surfaceRingBell(_ surface: TerminalSurface) { window?.ringBell() }
    public func surfaceNeedsAttention(_ surface: TerminalSurface) { window?.requestAttention() }

    public func surfaceReadClipboard(_ surface: TerminalSurface) -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    public func surface(_ surface: TerminalSurface, writeClipboard text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    public func surfaceTextInputChanged(_ surface: TerminalSurface) {
        terminalView.inputContext?.invalidateCharacterCoordinates()
        terminalView.announceFindField()
    }

    public func surfaceFinishedComposition(_ surface: TerminalSurface) { terminalView.keys.compositionFinished() }
    public func surfaceNoticeDismissed(_ surface: TerminalSurface) { LiveSettings.shared.dismissMistakes() }

    public func surface(_ surface: TerminalSurface, dragOut text: String, image: CGImage, frame: CGRect) {
        terminalView.dragOut(text, image: image, frame: frame)
    }
}

private extension TerminalSurface.Command {
    init(_ command: AppCommand) {
        switch command {
        case .copy: self = .copy
        case .paste: self = .paste
        case .selectAll: self = .selectAll
        case .find: self = .find
        case .findNext: self = .findNext
        case .findPrevious: self = .findPrevious
        case .clear: self = .clear
        case .increaseFontSize: self = .fontBigger
        case .decreaseFontSize: self = .fontSmaller
        case .resetFontSize: self = .fontReset
        }
    }
}
