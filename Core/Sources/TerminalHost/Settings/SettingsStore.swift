import Foundation

/// 配置文件（`~/chloe-term/config.txt`）的读取：建目录、从旧目录迁移、写默认文件、逐项校验。
public struct SettingsStore {
    /// 相对路径的背景图从这个目录算起
    public let configDirectory: String
    public let configPath: String
    private let legacyConfigPath: String

    /// `homeDirectory`：测试时可以指到临时目录
    public init(homeDirectory: String = HostUser.homeDirectory) {
        configDirectory = PosixPath.join(homeDirectory, "chloe-term")
        configPath = PosixPath.join(configDirectory, "config.txt")
        legacyConfigPath = PosixPath.join(homeDirectory, "Strange-term", "config.txt")
    }

    /// 读一次配置（原版 `readSettings`，每开一个窗口读一次）。任何一步失败都退回默认值，不会抛错。
    public func load() -> Settings {
        prepareConfigFile()
        return readConfigFile() ?? Settings()
    }

    private func prepareConfigFile() {
        let files = FileManager.default
        if !FileAccess.exists(configDirectory) {
            try? files.createDirectory(atPath: configDirectory, withIntermediateDirectories: true)
        }
        if !FileAccess.exists(configPath), FileAccess.exists(legacyConfigPath) {
            try? FileAccess.copyContents(from: legacyConfigPath, to: configPath)
        }
        if !FileAccess.exists(configPath) {
            try? Data(Settings.defaultFileContents.utf8).write(to: URL(fileURLWithPath: configPath))
        }
    }

    /// 文件读不出来或不是合法 JSON 时为 nil（整份退回默认值）
    private func readConfigFile() -> Settings? {
        guard let data = FileManager.default.contents(atPath: configPath),
              var user = try? JSONText.parse(String(decoding: data, as: UTF8.self)) else { return nil }

        // 旧配置里文字颜色叫 color
        if case .object(var members) = user, let color = members["color"], color.isTruthy,
           members["textColor"]?.isTruthy != true {
            members["textColor"] = color
            user = .object(members)
        }

        var settings = Settings(sanitizing: user)
        settings.backgroundImage = settings.backgroundImage.flatMap(existingImagePath)
        return settings
    }

    private func existingImagePath(_ written: String) -> String? {
        let trimmed = JSText.trim(written)
        guard !trimmed.isEmpty else { return nil }
        let path = PosixPath.isAbsolute(trimmed) ? trimmed : PosixPath.join(configDirectory, trimmed)
        return FileAccess.exists(path) ? PosixPath.resolvedForFileURL(path) : nil
    }
}

/// node `fs` 里几个和 FileManager 行为不同的操作
enum FileAccess {
    /// `fs.existsSync`
    static func exists(_ path: String) -> Bool {
        // 带 NUL 的路径交给 C 函数会被截断成另一个文件，node 直接当不存在
        !path.utf8.contains(0) && access(path, F_OK) == 0
    }

    /// `fs.copyFileSync`：内容 + 权限位，不带扩展属性和修改时间（`copyItem` 会带）；目标是软链接时写到它指向的地方
    static func copyContents(from source: String, to destination: String) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: source))
        var info = stat()
        guard stat(source, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
        try data.write(to: URL(fileURLWithPath: destination))
        chmod(destination, info.st_mode & 0o7777)
    }
}
