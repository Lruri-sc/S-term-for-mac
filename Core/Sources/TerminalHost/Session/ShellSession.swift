import Foundation

/// 一个窗口背后的登录 shell（原版 main.js 里按窗口管理的那一套）：
/// 拉起、失败时退到 /bin/sh、登录行、退出时决定关不关窗。在主线程上用，回调也在主线程上。
public final class ShellSession {
    /// 要显示的内容（码点）：登录行、shell 的输出、退出提示
    public var onOutput: (([UInt32]) -> Void)?
    /// shell 结束了，窗口该关了
    public var onClose: (() -> Void)?

    private let shell: String
    private let homeDirectory: String
    private let environment: ShellEnvironment
    private var process: PTYProcess?
    private var userTyped = false

    /// - Parameters:
    ///   - appVersion: 报给 shell 的 TERM_PROGRAM_VERSION
    ///   - shell: 默认取 $SHELL
    public convenience init(appVersion: String, shell: String = LoginShell.resolve(), homeDirectory: String = HostUser.homeDirectory) {
        self.init(environment: ShellEnvironment(homeDirectory: homeDirectory, appVersion: appVersion), shell: shell, homeDirectory: homeDirectory)
    }

    init(environment: ShellEnvironment, shell: String, homeDirectory: String) {
        self.environment = environment
        self.shell = shell
        self.homeDirectory = homeDirectory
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

    /// 窗口关闭：给 shell 发 SIGHUP，之后不再有回调
    public func end() {
        process?.terminate()
        process = nil
    }

    private func launch(_ executable: String, _ arguments: [String], _ columns: Int, _ rows: Int) -> PTYProcess? {
        try? PTYProcess(executable: executable, arguments: arguments, environment: environment,
                        directory: homeDirectory, columns: columns, rows: rows)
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
