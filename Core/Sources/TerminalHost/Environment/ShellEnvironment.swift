import Darwin.crt_externs
import Foundation

/// 传给 shell 的环境变量（原版 `buildTerminalEnv`，加上 node-pty 补的那一项）
public struct ShellEnvironment: Equatable {
    public struct Variable: Equatable {
        public let name: String
        public var value: String

        public init(_ name: String, _ value: String) {
            self.name = name
            self.value = value
        }
    }

    /// 按传给 shell 的顺序排列，名字不重复
    public private(set) var variables: [Variable]

    /// - Parameters:
    ///   - inherited: app 自己的环境
    ///   - homeDirectory: shell 看到的 $HOME
    ///   - directory: shell 的起始目录
    ///   - appVersion: 报给 shell 的 TERM_PROGRAM_VERSION
    public init(inherited: [Variable] = ShellEnvironment.processVariables(),
                homeDirectory: String = HostUser.homeDirectory,
                directory: String? = nil,
                userName: String = HostUser.name,
                appVersion: String) {
        variables = inherited
        removeXcodeVariables()

        let standardPaths = ["/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin", "/opt/homebrew/bin",
                             PosixPath.join(homeDirectory, ".local/bin"), PosixPath.join(homeDirectory, "bin")]
        let existingPaths = (self["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        self["PATH"] = (existingPaths + standardPaths).filter { seen.insert($0).inserted }.joined(separator: ":")

        self["SHELL_SESSIONS_DISABLE"] = "1"
        self["TERM"] = "xterm-256color"
        self["COLORTERM"] = "truecolor"
        self["CLICOLOR"] = "1"
        // 这两个的意思是"输出不是终端也照样上色"，管道和重定向里会全是转义码
        self["CLICOLOR_FORCE"] = nil
        self["FORCE_COLOR"] = nil
        self["TERM_PROGRAM"] = "S-term"
        self["TERM_PROGRAM_VERSION"] = appVersion
        self["HOME"] = homeDirectory
        self["USER"] = userName
        for name in ["LANG", "LC_ALL"] where (self[name] ?? "").isEmpty { self[name] = "en_US.UTF-8" }
        // node-pty 按起始目录写的；不改的话 shell 继承到的是启动 app 的那个目录。$HOME 是空串时，起始目录才真的是那里
        let directory = directory ?? homeDirectory
        self["PWD"] = directory.isEmpty ? FileManager.default.currentDirectoryPath : directory
    }

    /// 赋值时已有的留在原位，没有的加到末尾；赋 nil 是删掉
    public private(set) subscript(name: String) -> String? {
        get { variables.first { $0.name == name }?.value }
        set {
            guard let index = variables.firstIndex(where: { $0.name == name }) else {
                if let newValue { variables.append(Variable(name, newValue)) }
                return
            }
            if let newValue { variables[index].value = newValue } else { variables.remove(at: index) }
        }
    }

    /// 本进程当前的环境，和 node 的 `process.env` 看到的一样：没有 "=" 的丢掉，重名的取第一个
    public static func processVariables() -> [Variable] {
        var result: [Variable] = []
        var seen = Set<[UInt8]>()
        var entry = _NSGetEnviron().pointee
        while let line = entry?.pointee {
            defer { entry = entry?.advanced(by: 1) }
            // 按码点找等号、按字节比名字：值以组合字符开头时，它在 String 里会和等号并成一个字符
            let text = String(cString: line).unicodeScalars
            guard let separator = text.firstIndex(of: "="), separator != text.startIndex else { continue }
            let name = String(text[..<separator])
            if seen.insert(Array(name.utf8)).inserted { result.append(Variable(name, String(text[text.index(after: separator)...]))) }
        }
        return result
    }

    /// 从 Xcode 里运行时，它往 app 的环境里塞了一批调试用的变量；shell 继承了 DYLD_* 会让里面跑的程序加载错库。
    /// 只在认出是 Xcode 启动的时候删：用户自己在别处设的同名变量，原版是照传的。
    private mutating func removeXcodeVariables() {
        guard variables.contains(where: { $0.name.hasPrefix("__XCODE_") }) else { return }
        let prefixes = ["__XCODE_", "__XPC_", "DYLD_", "OS_ACTIVITY_", "OS_LOG_", "MTL_", "METAL_"]
        let names: Set = ["NSUnbufferedIO", "CA_ASSERT_MAIN_THREAD_TRANSACTIONS", "CA_DEBUG_TRANSACTIONS",
                          "LLVM_PROFILE_FILE", "PACKAGE_RESOURCE_BUNDLE_PATH", "PACKAGE_RESOURCE_BUNDLE_URL"]
        variables.removeAll { variable in
            names.contains(variable.name) || prefixes.contains { variable.name.hasPrefix($0) }
        }
    }
}

/// 要拉起哪个 shell（原版 `resolveShellPath`）
public enum LoginShell {
    static let fallback = "/bin/sh"

    /// $SHELL，没设就 /bin/zsh；文件不存在则退到 /bin/sh
    public static func resolve(_ shell: String? = getenv("SHELL").map { String(cString: $0) }) -> String {
        let wanted = shell.flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        return FileAccess.exists(wanted) ? wanted : fallback
    }
}
