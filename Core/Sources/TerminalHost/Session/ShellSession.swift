import Foundation

/// 一个窗口背后的登录 shell（原版 main.js 里按窗口管理的那一套）：
/// 拉起、失败时退到 /bin/sh、登录行、退出时决定关不关窗。在主线程上用，回调也在主线程上。
public final class ShellSession {
    /// 要显示的内容（码点）：登录行、shell 的输出、退出提示
    public var onOutput: (([UInt32]) -> Void)?
    /// shell 结束了，窗口该关了
    public var onClose: (() -> Void)?

    private let shell: String
    /// 从哪儿开始，依次去试
    private let directories: [String]
    private let environment: ShellEnvironment
    private var process: PTYProcess?
    private var userTyped = false

    /// - Parameters:
    ///   - appVersion: 报给 shell 的 TERM_PROGRAM_VERSION
    ///   - directory: 从哪个目录开始；没给，或者进不去，就从家目录开始
    ///   - shell: 默认取 $SHELL
    public init(appVersion: String, directory: String? = nil, shell: String = LoginShell.resolve(), homeDirectory: String = HostUser.homeDirectory) {
        self.shell = shell
        // 能不能进留给子进程去试：目录在断了的网络盘上时，问一下就会卡住，不能在主线程上问
        directories = [directory, homeDirectory].compactMap { $0 }
        environment = ShellEnvironment(homeDirectory: homeDirectory, directory: directory, appVersion: appVersion)
    }

    deinit { end() }

    /// 拉起 shell 并立即（同步）交出登录行，保证排在 shell 的任何输出前面。
    /// 原版先按 80×30 拉起，页面量出实际大小之后再改；这里窗口已经量好了，直接给实际大小
    public func start(columns: Int, rows: Int) {
        end()
        userTyped = false
        guard let process = launch(shell, ["--login"], columns, rows) ?? launch(LoginShell.fallback, [], columns, rows) else { return }
        self.process = process
        process.onOutput = { [weak self] in self?.onOutput?($0) }
        process.onExit = { [weak self] in self?.shellExited($0) }
        show(SessionMessage.lastLogin())
    }

    /// 写给 shell。`fromUser`：是不是用户自己敲 / 粘贴的（引擎的自动应答、鼠标上报不算）
    public func send(_ bytes: [UInt8], fromUser: Bool) {
        guard let process, !bytes.isEmpty else { return }
        if fromUser { userTyped = true }
        process.write(bytes, isReply: !fromUser)
    }

    /// 改终端大小
    public func resize(columns: Int, rows: Int) {
        process?.resize(columns: columns, rows: rows)
    }

    /// 除了 shell 还在跑的程序，关窗会把它们一起结束。用户一个键都没敲过的话，在跑的只是 shell 自己的启动脚本，不算
    public var runningPrograms: [String] { userTyped ? process?.otherPrograms ?? [] : [] }

    /// 用户现在所在的目录；shell 已经退了就不知道了
    public var currentDirectory: String? { process?.currentDirectory }

    /// 窗口关闭：给 shell 发 SIGHUP，之后不再有回调
    public func end() {
        process?.terminate()
        process = nil
    }

    private func launch(_ executable: String, _ arguments: [String], _ columns: Int, _ rows: Int) -> PTYProcess? {
        try? PTYProcess(executable: executable, arguments: arguments, environment: environment,
                        directories: directories, columns: columns, rows: rows)
    }

    /// shell 自己退出就关窗。只有一种情况留着：用户一个键都没敲、shell 就异常退出了 ——
    /// 多半是启动脚本出错，窗口一闪而过的话连报错都看不到。
    private func shellExited(_ status: PTYProcess.ExitStatus) {
        process = nil
        let clean = status.exitCode == 0 && status.signal == 0
        if clean || userTyped {
            onClose?()
        } else {
            show(SessionMessage.exited(code: status.exitCode))
        }
    }

    private func show(_ text: String) {
        onOutput?(text.unicodeScalars.map(\.value))
    }
}
