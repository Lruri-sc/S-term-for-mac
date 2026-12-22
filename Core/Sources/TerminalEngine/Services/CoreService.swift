/// ANSI 模式（SM / RM）
struct AnsiModes {
    var insertMode = false
}

/// DEC 私有模式（DECSET / DECRST）
struct DecPrivateModes {
    var applicationCursorKeys = false
    var applicationKeypad = false
    var bracketedPasteMode = false
    /// DECSCUSR 设的，nil 表示用选项里的默认值
    var cursorBlink: Bool?
    var cursorStyle: CursorStyle?
    var origin = false
    var reverseWraparound = false
    var sendFocus = false
    var synchronizedOutput = false
    var wraparound = true
}

/// 终端模式，以及往程序那头回话的出口（CoreService）
final class CoreService {
    var isCursorHidden = false
    var modes = AnsiModes()
    var decPrivateModes = DecPrivateModes()
    var onData: ((String) -> Void)?

    func reset() {
        modes = AnsiModes()
        decPrivateModes = DecPrivateModes()
    }

    func triggerDataEvent(_ data: String) {
        onData?(data)
    }
}
