import Darwin

/// 当前用户，取法和 node 的 `os` 模块一致
public enum HostUser {
    /// `os.homedir()`：设了 $HOME 就用它（哪怕是空串），没设才查 passwd
    public static var homeDirectory: String {
        if let home = getenv("HOME") { return String(cString: home) }
        return passwordEntry { String(cString: $0.pw_dir) } ?? "/"
    }

    /// `os.userInfo().username`：总是查 passwd，不看 $USER
    public static var name: String {
        passwordEntry { String(cString: $0.pw_name) } ?? ""
    }

    private static func passwordEntry<T>(_ read: (passwd) -> T) -> T? {
        var capacity = max(sysconf(_SC_GETPW_R_SIZE_MAX), 1024)
        while true {
            let strings = UnsafeMutablePointer<CChar>.allocate(capacity: capacity)
            defer { strings.deallocate() }
            var entry = passwd()
            var found: UnsafeMutablePointer<passwd>?
            let error = getpwuid_r(geteuid(), &entry, strings, capacity, &found)
            if error == ERANGE { capacity *= 2; continue }
            return error == 0 && found != nil ? read(entry) : nil
        }
    }
}
