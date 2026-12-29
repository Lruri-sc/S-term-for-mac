import AppKit

/// 菜单发给终端内容的命令；原始值就是原版 `app-command` 消息里的字符串。
///
/// New Window 不在这里：它由外壳自己处理，不经过内容。
public enum AppCommand: String, CaseIterable, Sendable {
    case copy
    case paste
    case selectAll = "select-all"
    case find
    case findNext = "find-next"
    case findPrevious = "find-prev"
    case clear
    case increaseFontSize = "font-bigger"
    case decreaseFontSize = "font-smaller"
    case resetFontSize = "font-reset"
}

/// 给一个窗口造内容。`directory`：shell 从哪个目录开始，nil 是家目录。
public typealias MakeContent = @MainActor (_ window: TerminalWindowHost, _ directory: String?) -> TerminalContent

/// 一个窗口里的终端内容。外壳只管窗口、菜单和生命周期，内容由 TerminalUI 实现。
@MainActor
public protocol TerminalContent: AnyObject {
    /// 占满窗口内容区的视图。底色、绘制、键鼠事件都归它；外壳会把它设成第一响应者。
    var view: NSView { get }

    /// 正好放下这么多列、这么多行，内容区要多大。
    func size(columns: Int, rows: Int) -> NSSize

    /// 窗口的大小和所在屏幕都定了、还没显示时调用一次。
    func start()

    /// 除了 shell 还在跑的程序，关掉窗口会把它们一起结束。
    var runningPrograms: [String] { get }

    /// 用户现在所在的目录，从这个窗口新开的窗口接着用；不知道时是 nil。
    var currentDirectory: String? { get }

    /// 执行菜单命令。
    func perform(_ command: AppCommand)

    /// 窗口关闭或应用退出时调用一次，在这里结束 shell。之后不会再收到命令。
    func close()
}

/// 内容向外壳提的要求。外壳持有内容，所以内容要弱引用它。
@MainActor
public protocol TerminalWindowHost: AnyObject {
    /// 换窗口标题。
    func setTitle(_ title: String)

    /// 关掉这个窗口（shell 退出时用）。
    func closeWindow()

    /// 在鼠标处弹出右键菜单，菜单收起后才返回。
    func showContextMenu()

    /// 响铃。连着来一串只响一声，调用方不用自己节流。
    func ringBell()

    /// 里面的程序做完了，或者等着用户回话：用户没在看的话，提醒一下。也不用自己节流。
    func requestAttention()

    /// 用默认浏览器打开链接；不是 http / https 的一律忽略。
    func openExternal(_ link: String)

    /// 打开输出里提到的文件或文件夹，知道行号就跳过去。
    func openFile(_ path: String, line: Int?, column: Int?)
}
