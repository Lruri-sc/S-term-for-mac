import Basics
import RowLayout
import TerminalEngine

/// 引擎自己不回答的几种查询，在这里应答：
/// - OSC 10 / 11：前景 / 背景色。自动判断深浅主题的程序（neovim、用 termbg 的 Rust TUI）全靠它，没应答就一律按深色画
/// - OSC 4：调色板
/// - XTVERSION：终端名称版本
/// - OSC 7501：认不认程序的进展报告，答了它才会报告
///
/// 另外两种状态引擎收到了但不往外说，也在这里记：光标形状（DECSCUSR），鼠标上报用不用 SGR 编码（1006）。
struct TerminalQueries {
    var foreground: () -> String
    var background: () -> String
    var palette: () -> Palette
    var reply: (String) -> Void
    var cursorStyleChanged: (_ shape: CursorShape, _ blinks: Bool) -> Void
    var mouseEncodingChanged: (_ isSGR: Bool) -> Void
    var statusReported: (_ report: String) -> Void

    private static let terminator = "\u{1B}\\"

    func install(on parser: ParserHooks) {
        // 设置颜色的请求不理会，但也算处理过了
        parser.registerOscHandler(10) { data in
            if data == "?" { reply("\u{1B}]10;\(foreground())\(Self.terminator)") }
            return true
        }
        parser.registerOscHandler(11) { data in
            if data == "?" { reply("\u{1B}]11;\(background())\(Self.terminator)") }
            return true
        }
        parser.registerOscHandler(4) { data in
            answerPalette(data)
            return true
        }
        parser.registerOscHandler(7501) { data in
            if data.first == "?" { reply("\u{1B}]7501;?\(Self.terminator)") } else { statusReported(data) }
            return true
        }
        parser.registerCsiHandler(prefix: ">", final: "q") { _ in
            reply("\u{1B}P>|S-term(1.0)\(Self.terminator)")
            return true
        }
        parser.registerCsiHandler(intermediates: " ", final: "q") { parameters in
            let style = parameters.first?.first ?? 0
            guard (0...6).contains(style) else { return false }
            cursorStyleChanged(style >= 5 ? .bar : style >= 3 ? .underline : .block, style == 0 || style % 2 == 1)
            return true
        }
        // 返回 false 让引擎照常处理这条模式
        parser.registerCsiHandler(prefix: "?", final: "h") { parameters in
            if parameters.contains(where: { $0.first == 1006 }) { mouseEncodingChanged(true) }
            return false
        }
        parser.registerCsiHandler(prefix: "?", final: "l") { parameters in
            if parameters.contains(where: { $0.first == 1006 }) { mouseEncodingChanged(false) }
            return false
        }
    }

    /// "n;?" 或 "n;?;m;?"，可以一次问好几个
    private func answerPalette(_ data: String) {
        let parts = data.split(separator: ";", omittingEmptySubsequences: false)
        for index in stride(from: 0, to: parts.count - 1, by: 2) where parts[index + 1] == "?" {
            guard let number = Self.leadingInteger(parts[index]), (0..<256).contains(number) else { continue }
            let color = palette()[number]
            let channels = [color >> 16 & 255, color >> 8 & 255, color & 255].map { channel -> String in
                let hex = String(channel, radix: 16)
                let wide = hex.count == 1 ? "0" + hex : hex
                return wide + wide                         // 8 位扩成 16 位：ff → ffff
            }
            reply("\u{1B}]4;\(number);rgb:\(channels.joined(separator: "/"))\(Self.terminator)")
        }
    }

    /// 等价于 parseInt(text, 10)：前面可以有空白，后面跟着别的字符也不管
    private static func leadingInteger(_ text: Substring) -> Int? {
        let trimmed = text.drop { $0.isWhitespace }
        let isNegative = trimmed.first == "-"
        let digits = trimmed.dropFirst(isNegative || trimmed.first == "+" ? 1 : 0).prefix { $0.isASCII && $0.isNumber }
        return Int(digits).map { isNegative ? -$0 : $0 }
    }
}
