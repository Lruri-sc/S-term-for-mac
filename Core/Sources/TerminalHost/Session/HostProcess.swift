import Darwin

/// 机器上的一个进程，知道编号就能打听。都是直接问内核，不用它配合
struct HostProcess: Equatable {
    let pid: pid_t

    static let shells: Set = ["sh", "bash", "dash", "zsh", "ksh", "csh", "tcsh", "fish"]
    private static let interpreters = shells.union(["node", "ruby", "perl"])

    /// 一类进程，先启动的在前。`kind`：PROC_TTY_ONLY 是某个终端里的，PROC_PGRP_ONLY 是某个进程组的
    static func list(_ kind: Int32, _ number: UInt32) -> [HostProcess] {
        let stride = MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: Int(max(0, proc_listpids(UInt32(kind), number, nil, 0))) / stride)
        let used = proc_listpids(UInt32(kind), number, &pids, Int32(pids.count * stride))
        return pids.prefix(Int(max(0, used)) / stride).sorted().map(HostProcess.init)
    }

    /// 名字。已经退出、只是还没人收的没有名字
    var name: String? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size, info.pbsi_status != UInt32(SZOMB) else { return nil }
        return typedName ?? text(info.pbsi_comm)
    }

    /// 所在的目录。会问到文件系统，目录在断开的网络盘上时要卡很久，别在主线程上用
    var directory: String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = text(info.pvi_cdir.vip_path)
        return path.isEmpty ? nil : path
    }

    /// 用户敲的那个名字。内核记的是文件本身的名字，列出来常常没人认得：有的命令是个软链接，指向的文件以版本号为名；
    /// 脚本记的是解释器，jupyter 的进程叫 python3.12。别的用户的进程读不到这个
    private var typedName: String? {
        var request = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&request, 3, nil, &size, nil, 0) == 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&request, 3, &bytes, &size, nil, 0) == 0, size > 4 else { return nil }
        // 依次是：参数个数（4 字节）、程序文件的路径、补齐用的 0、各个参数
        let count = Int(bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        let arguments = bytes.prefix(size).dropFirst(4).drop { $0 != 0 }.drop { $0 == 0 }
            .split(separator: 0, maxSplits: 3, omittingEmptySubsequences: false).prefix(min(count, 3))
        guard let name = arguments.first.flatMap(fileName) else { return nil }
        guard HostProcess.interpreters.contains(name) || name.lowercased().hasPrefix("python") else { return name }
        // 跟着选项的多半没有脚本（bash -c 命令），只认 python -m 模块
        let script = arguments.dropFirst(arguments.count == 3 && arguments[1].elementsEqual("-m".utf8) ? 2 : 1).first
        return script.flatMap { $0.first == UInt8(ascii: "-") ? nil : fileName($0) } ?? name
    }

    /// 路径的最后一段。登录 shell 的写法是 "-zsh"，去掉那一横；有的程序会把整条命令写进去，太长的不要
    private func fileName(_ path: ArraySlice<UInt8>) -> String? {
        guard var name = path.split(separator: UInt8(ascii: "/")).last else { return nil }
        if name.first == UInt8(ascii: "-") { name.removeFirst() }
        return name.count <= 64 && name.contains { $0 != UInt8(ascii: ".") } ? String(decoding: name, as: UTF8.self) : nil
    }

    /// C 结构体里定长的字符数组
    private func text<Characters>(_ characters: Characters) -> String {
        withUnsafeBytes(of: characters) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
