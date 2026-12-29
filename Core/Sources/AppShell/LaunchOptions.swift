/// 命令行参数。
struct LaunchOptions {
    /// 仅供自动化测试：窗口以非激活方式显示、不抢焦点、不响铃、不打开外链、不记窗口大小。
    let noActivate: Bool

    init(arguments: [String]) {
        noActivate = arguments.contains("--no-activate")
    }
}
