/// 影响引擎行为的选项（OptionsService）。只列用得到的；写成 let 的在本应用里没有修改入口，就是原版默认值。
struct TerminalOptions {
    var cols = 80
    var rows = 24
    var scrollback = 1000
    /// 换行是否带回车，SM / RM 20 会改
    var convertEol = false
    /// DECSET / DECRST 12 会改
    var cursorBlink = false
    let cursorStyle = CursorStyle.block
    let tabStopWidth = 8
    /// 光标所在的逻辑行参不参与回流
    let reflowCursorLine = false
}

/// 光标形状
enum CursorStyle {
    case block, underline, bar
}

final class OptionsService {
    var rawOptions: TerminalOptions
    /// scrollback 变了之后
    var onScrollbackChange: (() -> Void)?

    init(cols: Int, rows: Int, scrollback: Int) {
        rawOptions = TerminalOptions()
        rawOptions.cols = cols
        rawOptions.rows = rows
        // 负数在原版里报错并保留默认值
        if scrollback >= 0 {
            rawOptions.scrollback = min(scrollback, MAX_BUFFER_SIZE)
        }
    }

    var scrollback: Int {
        get { rawOptions.scrollback }
        set {
            // 负数在原版里抛异常，什么都不改
            guard newValue >= 0 else { return }
            let value = min(newValue, MAX_BUFFER_SIZE)
            if value == rawOptions.scrollback { return }
            rawOptions.scrollback = value
            onScrollbackChange?()
        }
    }
}
