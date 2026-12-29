import AppKit

/// 让编辑器打开文件，跳到某一行。用的是各家自己提供的命令行工具；别家的 app 只能打开，跳不过去
enum LineJump: Equatable {
    /// 跑一下 app 里带的这个工具
    case tool(URL, [String])
    /// 带着这些参数打开 app
    case launch([String])

    init?(app: URL, path: String, line: Int, column: Int?) {
        guard line > 0, let identifier = Bundle(url: app)?.bundleIdentifier else { return nil }
        let contents = app.appendingPathComponent("Contents")
        let place = [path, String(line), column.map(String.init)].compactMap { $0 }.joined(separator: ":")
        let tool: String, arguments: [String]
        if identifier == "com.apple.dt.Xcode" {
            (tool, arguments) = ("Developer/usr/bin/xed", ["--line", String(line), path])
        } else if identifier.hasPrefix("dev.zed.") {
            (tool, arguments) = ("MacOS/cli", [place])
        } else if identifier.hasPrefix("com.sublimetext.") {
            (tool, arguments) = ("SharedSupport/bin/subl", [place])
        } else if identifier.hasPrefix("com.jetbrains.") {
            self = .launch(["--line", String(line)] + (column.map { ["--column", String($0)] } ?? []) + [path])
            return
        } else if let name = Self.codeName(in: contents) {
            (tool, arguments) = ("Resources/app/bin/" + name, ["--goto", place])
        } else {
            return nil
        }
        let url = contents.appendingPathComponent(tool)
        guard FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        self = .tool(url, arguments)
    }

    /// VS Code 和从它改出来的那些（Cursor 等等），命令行工具叫什么写在 product.json 里
    private static func codeName(in contents: URL) -> String? {
        struct Product: Decodable { let applicationName: String }
        let file = contents.appendingPathComponent("Resources/app/product.json")
        return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Product.self, from: $0).applicationName }
    }

    /// 没跑起来返回 false
    func run(in app: URL) -> Bool {
        switch self {
        case .tool(let tool, let arguments):
            let process = Process()
            process.executableURL = tool
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            return (try? process.run()) != nil
        case .launch(let arguments):
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = arguments
            // 已经开着的话，新的这个会把参数转交过去，自己退出
            configuration.createsNewApplicationInstance = true
            NSWorkspace.shared.openApplication(at: app, configuration: configuration)
            return true
        }
    }
}
