/// 各项终端模式（= term.modes）
public struct Modes: Equatable {
    /// DECCKM：方向键发 SS3 还是 CSI
    public let applicationCursorKeysMode: Bool
    /// DECKPAM：小键盘发应用序列
    public let applicationKeypadMode: Bool
    /// DECSET 2004：粘贴前后加标记
    public let bracketedPasteMode: Bool
    /// IRM：新字把后面的挤开
    public let insertMode: Bool
    /// 程序要了哪些鼠标事件："none" "x10" "vt200" "drag" "any"
    public let mouseTrackingMode: String
    /// DECOM：光标坐标相对滚动区
    public let originMode: Bool
    /// DECSET 45：退格可以退回上一行
    public let reverseWraparoundMode: Bool
    /// DECSET 1004：上报焦点变化
    public let sendFocusMode: Bool
    /// DECSET 2026：程序要求先别重画
    public let synchronizedOutputMode: Bool
    /// DECAWM：写到行尾自动折行
    public let wraparoundMode: Bool

    init(_ core: CoreTerminal) {
        let modes = core.coreService.decPrivateModes
        applicationCursorKeysMode = modes.applicationCursorKeys
        applicationKeypadMode = modes.applicationKeypad
        bracketedPasteMode = modes.bracketedPasteMode
        insertMode = core.coreService.modes.insertMode
        mouseTrackingMode = core.coreMouseService.activeProtocol.rawValue
        originMode = modes.origin
        reverseWraparoundMode = modes.reverseWraparound
        sendFocusMode = modes.sendFocus
        synchronizedOutputMode = modes.synchronizedOutput
        wraparoundMode = modes.wraparound
    }
}
