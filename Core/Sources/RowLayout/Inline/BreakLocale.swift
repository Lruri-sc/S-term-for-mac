import TextStack

/// 断行用的语言：和 Chrome 一样跟着界面语言走
enum BreakLocale {
    /// Chromium 自带的 ICU 默认用 normal 档的断行规则（小假名、长音符前面能断），系统的默认是 strict，要写明
    static let lineBreaking = TextLocale.current.identifier + "@lb=normal"
}
