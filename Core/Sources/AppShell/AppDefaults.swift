import Foundation

/// 应用自己的系统偏好，取值与原版（Electron）相同。
enum AppDefaults {
    /// 要在创建 NSApplication 之前调用，有几项 AppKit 启动时就读走了。
    static func install() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [
            // 命令行参数不当成要打开的文件
            "NSTreatUnknownArgumentsAsOpen": "NO",
            // 窗口被完全挡住时，shell 的输出也要照常处理
            "NSAppSleepDisabled": true,
            // 异常直接崩溃，不要被事件循环吞掉后带着坏状态继续跑
            "NSApplicationCrashOnExceptions": true
        ])

        // 按住字母键连发，而不是弹出重音字符选单
        defaults.set(false, forKey: "ApplePressAndHoldEnabled")

        // 界面方向跟随应用实际用的语言（阿拉伯语、希伯来语等从右往左）。
        // 全局域里已经有反映系统语言的值，得写进自己的域才盖得过去
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        defaults.set(true, forKey: "AppleTextDirection")
        defaults.set(NSLocale.characterDirection(forLanguage: language) == .rightToLeft, forKey: "NSForceRightToLeftWritingDirection")
    }
}
