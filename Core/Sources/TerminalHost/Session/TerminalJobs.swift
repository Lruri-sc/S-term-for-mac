import Darwin

/// 一个终端里在跑什么。都是直接问内核，不用 shell 配合
struct TerminalJobs {
    let terminal: PseudoTerminal
    /// 最先拉起的那个进程，一般就是登录 shell
    let leader: pid_t

    /// 关掉窗口也不会丢东西的程序：里面的内容留在后台，重新连上就能接着用。系统的"终端"默认放过的也是这两个
    private static let detachable: Set = ["tmux", "screen"]

    /// 除了 `leader`，还在跑的程序的名字。前台的、后台的、被 Ctrl+Z 停住的都算；先启动的在前，重名的只列一次
    var programs: [String] {
        var names: [String] = []
        for pid in processes.sorted() where pid != leader {
            guard let name = program(pid), !names.contains(name) else { continue }
            names.append(name)
        }
        return names
    }

    /// 前台程序所在的目录。问不到（换了用户、正好退出）就看 `leader` 的
    var directory: String? {
        directory(of: tcgetpgrp(terminal.master)) ?? directory(of: leader)
    }

    private var processes: [pid_t] {
        var device = stat()
        guard fstat(terminal.slave, &device) == 0 else { return [] }
        let kind = UInt32(PROC_TTY_ONLY), number = UInt32(bitPattern: device.st_rdev), stride = MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: Int(max(0, proc_listpids(kind, number, nil, 0))) / stride)
        let used = proc_listpids(kind, number, &pids, Int32(pids.count * stride))
        return Array(pids.prefix(Int(max(0, used)) / stride))
    }

    /// 已经退出、只是还没人收的不算
    private func program(_ pid: pid_t) -> String? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size, info.pbsi_status != UInt32(SZOMB) else { return nil }
        let name = typedName(of: pid) ?? text(info.pbsi_comm)
        return TerminalJobs.detachable.contains(name) ? nil : name
    }

    /// 用户敲的那个名字（argv[0] 的最后一段）。内核记的是文件本身的名字：有的命令是个软链接，指向的文件以版本号为名，
    /// 列出来没人认得。别的用户的进程读不到这个；有的程序会把整条命令写进去，太长的也不要
    private func typedName(of pid: pid_t) -> String? {
        var request = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&request, 3, nil, &size, nil, 0) == 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, 3, &bytes, &size, nil, 0) == 0 else { return nil }
        // 依次是：参数个数（4 字节）、程序文件的路径、补齐用的 0、各个参数
        let arguments = bytes.prefix(size).dropFirst(4).drop { $0 != 0 }.drop { $0 == 0 }
        guard var name = arguments.prefix(while: { $0 != 0 }).split(separator: UInt8(ascii: "/")).last else { return nil }
        if name.first == UInt8(ascii: "-") { name.removeFirst() }          // 登录 shell 的写法："-zsh"
        return (1...64).contains(name.count) ? String(decoding: name, as: UTF8.self) : nil
    }

    private func directory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = text(info.pvi_cdir.vip_path)
        return path.isEmpty ? nil : path
    }

    /// C 结构体里定长的字符数组
    private func text<Characters>(_ characters: Characters) -> String {
        withUnsafeBytes(of: characters) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
