import AppKit

/// 应用入口。
public enum TerminalApplication {
    /// 启动应用、进入事件循环，不返回。只能在主线程上调用；每开一个窗口调用一次 `makeContent`。
    public static func run(makeContent: @escaping MakeContent) -> Never {
        // main.swift 的顶层代码在 Swift 5 模式下不算 MainActor，所以在这里断言，而不是标在函数上
        MainActor.assumeIsolated {
            AppDefaults.install()
            let app = NSApplication.shared
            let options = LaunchOptions(arguments: CommandLine.arguments)
            let controller = AppController(options: options, defaults: options.noActivate ? nil : .standard, makeContent: makeContent)
            app.delegate = controller
            // NSApplication 不持有 delegate
            withExtendedLifetime(controller) { app.run() }
        }
        exit(EXIT_SUCCESS)
    }
}
