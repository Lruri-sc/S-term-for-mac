import Darwin

/// 一个终端里在跑什么
struct TerminalJobs {
    let terminal: PseudoTerminal
    /// 最先拉起的那个进程，一般就是登录 shell
    let leader: pid_t

    /// 关掉窗口也不会丢东西的程序：里面的内容留在后台，重新连上就能接着用。系统的"终端"默认放过的也是这两个
    private static let detachable: Set = ["tmux", "screen"]

    /// 除了 `leader`，还在跑的程序的名字。前台的、后台的、被 Ctrl+Z 停住的都算；先启动的在前，重名的只列一次
    var programs: [String] {
        var device = stat()
        guard fstat(terminal.slave, &device) == 0 else { return [] }
        var names: [String] = []
        for process in HostProcess.list(onTerminal: device.st_rdev) where process.pid != leader {
            guard let name = process.name, !TerminalJobs.detachable.contains(name), !names.contains(name) else { continue }
            names.append(name)
        }
        return names
    }
}

/// 终端的前台：现在敲的键是谁在收
public struct ForegroundJob: Equatable {
    /// 进程组的编号
    public let group: pid_t
    /// 登录 shell 的。和 `group` 一样，就是 shell 在等着敲命令
    public let shell: pid_t
    /// 程序所在的目录；问不到（换了用户、正好退出）就看 shell 的
    public let directory: String?

    /// 别在主线程上建，见 `HostProcess.directory`
    init(group: pid_t, shell: pid_t) {
        self.group = group
        self.shell = shell
        directory = HostProcess(pid: group).directory ?? HostProcess(pid: shell).directory
    }
}
