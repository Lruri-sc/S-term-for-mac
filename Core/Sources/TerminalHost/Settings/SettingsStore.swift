import Foundation
import ImageIO

/// 配置文件（`~/chloe-term/config.txt`）的读取：建目录、从旧目录迁移、写默认文件、逐项校验。
struct SettingsStore {
    /// 读一次的结果
    struct Reading: Equatable {
        /// 文件的原文；没有文件、读不了的时候是 nil
        var contents: Data?
        /// 整份都没法用的时候是 nil
        var settings: Settings?
        /// 写错的地方，一条一句
        var mistakes: [String] = []
    }

    private let homeDirectory: String
    /// 相对路径的背景图从这个目录算起
    private let configDirectory: String
    let configPath: String
    private let legacyConfigPath: String

    init(homeDirectory: String) {
        self.homeDirectory = homeDirectory
        configDirectory = PosixPath.join(homeDirectory, "chloe-term")
        configPath = PosixPath.join(configDirectory, "config.txt")
        legacyConfigPath = PosixPath.join(homeDirectory, "Strange-term", "config.txt")
    }

    /// 没有配置文件就建一个。建不了也不要紧，用默认值
    func prepareConfigFile() {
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

    func read() -> Reading {
        guard let contents = FileManager.default.contents(atPath: configPath) else {
            return Reading(mistakes: FileAccess.exists(configPath) ? ["the file can't be read"] : [])
        }
        let text = String(decoding: contents, as: UTF8.self)
        if JSText.trim(text).isEmpty { return Reading(contents: contents, mistakes: ["the file is empty"]) }
        var reading = Reading(contents: contents)
        do {
            let user = try JSONText.parse(text)
            guard case .object = user else { throw JSONSyntaxError(line: 1, reason: "missing \"{\"") }
            var settings = Settings(sanitizing: user, mistakes: &reading.mistakes)
            settings.backgroundImage = settings.backgroundImage.flatMap { imagePath($0, mistakes: &reading.mistakes) }
            reading.settings = settings
        } catch {
            reading.mistakes = (error as? JSONSyntaxError).map { ["line \($0.line): \($0.reason)"] } ?? []
        }
        return reading
    }

    /// 背景图的绝对路径，图不在的话是 nil
    private func imagePath(_ written: String, mistakes: inout [String]) -> String? {
        let trimmed = JSText.trim(written)
        let path = PosixPath.isAbsolute(trimmed) ? trimmed : PosixPath.join(configDirectory, trimmed)
        if FileAccess.exists(path) { return PosixPath.resolvedForFileURL(path) }
        mistakes.append("backgroundImage not found: \(displayed(path))")
        return nil
    }

    /// 给用户看的路径：家目录写成 ~。有人会把整张图的 data: 网址贴进来，太长的只留开头
    func displayed(_ path: String) -> String {
        String((path.hasPrefix(homeDirectory + "/") ? "~" + path.dropFirst(homeDirectory.count) : path).prefix(200))
    }
}

enum FileAccess {
    /// 是不是一张图。只看文件头，不解码；SVG 不归 ImageIO 管，读得出来就算
    static func isPicture(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        if url.pathExtension.lowercased() == "svg" { return FileManager.default.contents(atPath: path)?.isEmpty == false }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return false }
        return properties[kCGImagePropertyPixelWidth] != nil          // PDF 也认得出来，但没有像素，解不成图
    }

    // MARK: node `fs` 里和 FileManager 行为不同的操作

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
