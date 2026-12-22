import Basics
import RowLayout
import TerminalHost

/// 页面用到的几种颜色
struct PageColors: Equatable {
    let text: RGBA
    let background: RGBA
    /// 窗口本身的底色，背景色半透明时从下面透出来
    let window: RGBA

    init(_ styles: ValidatedStyles, window: RGBA) {
        (text, background) = (styles.textColor, styles.backgroundColor)
        self.window = window
    }

    func resolve(_ color: CellColor) -> RGBA {
        switch color {
        case .unset: return .clear
        case .text: return text
        case .page: return background
        case .rgb(let value): return RGBA(rgb: value)
        }
    }
}
