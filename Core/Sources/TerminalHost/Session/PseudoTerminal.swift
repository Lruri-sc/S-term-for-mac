import CPTY
import Darwin

/// 系统调用失败
public struct PTYError: Error, Equatable {
    public let operation: String
    public let code: Int32
}

/// 一对打开的伪终端 fd，初值照 node-pty（pty.cc 的 `PtyFork`）
struct PseudoTerminal {
    let master: Int32
    let slave: Int32
    private let slavePath: String

    init(columns: Int, rows: Int) throws {
        master = posix_openpt(O_RDWR | O_NOCTTY | O_CLOEXEC)
        guard master >= 0 else { throw PTYError(operation: "posix_openpt", code: errno) }
        do {
            var path = [CChar](repeating: 0, count: Int(PATH_MAX))
            guard grantpt(master) == 0, unlockpt(master) == 0, ptsname_r(master, &path, path.count) == 0 else {
                throw PTYError(operation: "ptsname", code: errno)
            }
            slavePath = String(cString: path)
            slave = open(path, O_RDWR | O_NOCTTY | O_CLOEXEC)
            guard slave >= 0 else { throw PTYError(operation: "open", code: errno) }
        } catch {
            close(master)
            throw error
        }
        var attributes = PseudoTerminal.initialAttributes()
        tcsetattr(slave, TCSANOW, &attributes)
        PseudoTerminal.setSize(of: master, columns: columns, rows: rows)
        _ = fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK)
    }

    func closeBoth() {
        close(master)
        close(slave)
    }

    /// 尺寸真的变了的话，内核会给前台进程组发 SIGWINCH
    static func setSize(of descriptor: Int32, columns: Int, rows: Int) {
        var size = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: columns), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(descriptor, TIOCSWINSZ, &size)
    }

    /// 在从端上拉起一个进程。文件不存在、不可执行、目录进不去时不抛错，表现为进程以退出码 1 结束。
    /// `directories` 依次去试，第一个进得去的算数
    func spawn(_ executable: String, arguments: [String], environment: ShellEnvironment, directories: [String]) throws -> pid_t {
        // 名字里没有 "/" 的到 PATH 里挨个目录找，execvp（node-pty 用的）就是这样
        let candidates = executable.contains("/") ? [executable] : (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/\(executable)" }
        let variables = environment.variables.map { "\($0.name)=\($0.value)" }
        let pid = withCStrings(candidates) { candidates in
            withCStrings([executable] + arguments) { argv in
                withCStrings(variables) { envp in
                    withCStrings(directories) { directories in cpty_spawn(slavePath, directories, candidates, argv, envp) }
                }
            }
        }
        guard pid > 0 else { throw PTYError(operation: "fork", code: errno) }
        return pid
    }

    private func withCStrings<R>(_ strings: [String], _ body: ([UnsafeMutablePointer<CChar>?]) -> R) -> R {
        let pointers = strings.map { strdup($0) }
        defer { pointers.forEach { free($0) } }
        return body(pointers + [nil])
    }

    private static func initialAttributes() -> termios {
        var term = termios()
        term.c_iflag = tcflag_t(ICRNL | IXON | IXANY | IMAXBEL | BRKINT | IUTF8)
        term.c_oflag = tcflag_t(OPOST | ONLCR)
        term.c_cflag = tcflag_t(CREAD | CS8 | HUPCL)
        term.c_lflag = tcflag_t(ICANON | ISIG | IEXTEN | ECHO | ECHOE | ECHOK | ECHOKE | ECHOCTL)
        let controlCharacters: [(Int32, cc_t)] = [
            (VEOF, 4), (VEOL, 0xFF), (VEOL2, 0xFF), (VERASE, 0x7F), (VWERASE, 23), (VKILL, 21), (VREPRINT, 18),
            (VINTR, 3), (VQUIT, 0x1C), (VSUSP, 26), (VSTART, 17), (VSTOP, 19), (VLNEXT, 22), (VDISCARD, 15),
            (VMIN, 1), (VTIME, 0), (VDSUSP, 25), (VSTATUS, 20),
        ]
        withUnsafeMutableBytes(of: &term.c_cc) { slots in
            for (index, value) in controlCharacters { slots[Int(index)] = value }
        }
        cfsetispeed(&term, speed_t(B38400))
        cfsetospeed(&term, speed_t(B38400))
        return term
    }
}
