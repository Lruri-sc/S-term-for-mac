// 程序来问、终端作答的序列

private let ESC = "\u{1B}"

extension InputHandler {
    /// CSI Ps c（DA1）
    func sendDeviceAttributesPrimary(_ params: Params) {
        if params[0] > 0 { return }
        coreService.triggerDataEvent(ESC + "[?1;2c")
    }

    /// CSI > Ps c（DA2）
    func sendDeviceAttributesSecondary(_ params: Params) {
        if params[0] > 0 { return }
        coreService.triggerDataEvent(ESC + "[>0;276;0c")
    }

    /// CSI Ps n：5 状态，6 光标位置（CPR）
    func deviceStatus(_ params: Params) {
        switch params[0] {
        case 5: coreService.triggerDataEvent(ESC + "[0n")
        case 6: coreService.triggerDataEvent(ESC + "[\(activeBuffer.y + 1);\(activeBuffer.x + 1)R")
        default: break
        }
    }

    /// CSI ? Ps n：只答光标位置
    func deviceStatusPrivate(_ params: Params) {
        if params[0] == 6 {
            coreService.triggerDataEvent(ESC + "[?\(activeBuffer.y + 1);\(activeBuffer.x + 1)R")
        }
    }

    /// DECRPM 应答里的状态值
    private enum ModeState: Int {
        case notRecognized = 0
        case set = 1
        case reset = 2
        case permanentlySet = 3
        case permanentlyReset = 4

        init(_ value: Bool) {
            self = value ? .set : .reset
        }
    }

    /// CSI Ps $ p / CSI ? Ps $ p（DECRQM）
    func requestMode(_ params: Params, ansi: Bool) {
        let mode = params[0]
        let state = ansi ? ansiModeState(mode) : privateModeState(mode)
        coreService.triggerDataEvent(ESC + "[\(ansi ? "" : "?")\(mode);\(state.rawValue)$y")
    }

    private func ansiModeState(_ mode: Int) -> ModeState {
        switch mode {
        case 2: return .permanentlyReset
        case 4: return ModeState(coreService.modes.insertMode)
        case 12: return .permanentlySet
        case 20: return ModeState(optionsService.rawOptions.convertEol)
        default: return .notRecognized
        }
    }

    private func privateModeState(_ mode: Int) -> ModeState {
        let modes = coreService.decPrivateModes
        let mouseProtocol = coreMouseService.activeProtocol
        let mouseEncoding = coreMouseService.activeEncoding
        switch mode {
        case 1: return ModeState(modes.applicationCursorKeys)
        case 6: return ModeState(modes.origin)
        case 7: return ModeState(modes.wraparound)
        case 8: return .permanentlySet
        case 9: return ModeState(mouseProtocol == .X10)
        case 12: return ModeState(optionsService.rawOptions.cursorBlink)
        case 25: return ModeState(!coreService.isCursorHidden)
        case 45: return ModeState(modes.reverseWraparound)
        case 66: return ModeState(modes.applicationKeypad)
        case 67: return .permanentlyReset
        case 1000: return ModeState(mouseProtocol == .VT200)
        case 1002: return ModeState(mouseProtocol == .DRAG)
        case 1003: return ModeState(mouseProtocol == .ANY)
        case 1004: return ModeState(modes.sendFocus)
        case 1005, 1015: return .permanentlyReset
        case 1006: return ModeState(mouseEncoding == .SGR)
        case 1016: return ModeState(mouseEncoding == .SGR_PIXELS)
        case 1048: return .set
        case 47, 1047, 1049: return ModeState(bufferService.buffers.active === bufferService.buffers.alt)
        case 2004: return ModeState(modes.bracketedPasteMode)
        case 2026: return ModeState(modes.synchronizedOutput)
        // 一个 emoji 由几个码点拼成也只算一个字，见 UnicodeEmoji。程序问过才敢这么算宽度
        case 2027: return unicodeService.activeVersion == "emoji" ? .permanentlySet : .notRecognized
        default: return .notRecognized
        }
    }

    /// DCS $ q Pt ST（DECRQSS）
    func requestStatusString(_ data: [UInt16]) {
        let options = optionsService.rawOptions
        let answer: String
        switch String(decoding: data, as: UTF16.self) {
        case "\"q":
            answer = "P1$r\(curAttrData.bg & BgFlags.PROTECTED != 0 ? 1 : 0)\"q"
        case "\"p":
            answer = "P1$r61;1\"p"
        case "r":
            answer = "P1$r\(activeBuffer.scrollTop + 1);\(activeBuffer.scrollBottom + 1)r"
        case "m":
            // 不管当前样式是什么都答 0，原版如此
            answer = "P1$r0m"
        case " q":
            // 答的是选项里的默认形状，不是 DECSCUSR 设的那个，原版如此
            let steadyStyle: Int
            switch options.cursorStyle {
            case .block: steadyStyle = 2
            case .underline: steadyStyle = 4
            case .bar: steadyStyle = 6
            }
            answer = "P1$r\(steadyStyle - (options.cursorBlink ? 1 : 0)) q"
        default:
            answer = "P0$r"
        }
        coreService.triggerDataEvent(ESC + answer + ESC + "\\")
    }
}
