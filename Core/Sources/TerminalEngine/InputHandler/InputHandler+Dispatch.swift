// 内置序列的分派。标识的拼法见 EscapeSequenceParser.identifier：前缀和中间字节在高位，结尾字节在低 8 位

extension InputHandler {
    func dispatchCsi(_ ident: UInt32, _ params: Params) {
        let final = Unicode.Scalar(UInt8(truncatingIfNeeded: ident))
        switch ident >> 8 {
        case 0: dispatchPlainCsi(final, params)
        case 0x3F: dispatchPrivateCsi(final, params)                    // CSI ?
        case 0x3E:                                                      // CSI >
            if final == "c" { sendDeviceAttributesSecondary(params) }
        case 0x20:                                                      // 中间字节是空格
            switch final {
            case "@": scrollLeft(params)
            case "A": scrollRight(params)
            case "q": setCursorStyle(params)
            default: break
            }
        case 0x21:                                                      // !
            if final == "p" { softReset() }
        case 0x22:                                                      // "
            if final == "q" { selectProtected(params) }
        case 0x24:                                                      // $
            if final == "p" { requestMode(params, ansi: true) }
        case 0x3F24:                                                    // CSI ? … $
            if final == "p" { requestMode(params, ansi: false) }
        case 0x27:                                                      // '
            switch final {
            case "}": insertColumns(params)
            case "~": deleteColumns(params)
            default: break
            }
        default: break
        }
    }

    private func dispatchPlainCsi(_ final: Unicode.Scalar, _ params: Params) {
        switch final {
        case "@": insertChars(params)
        case "A": cursorUp(params)
        case "B": cursorDown(params)
        case "C", "a": cursorForward(params)
        case "D": cursorBackward(params)
        case "E": cursorNextLine(params)
        case "F": cursorPrecedingLine(params)
        case "G", "`": cursorCharAbsolute(params)
        case "H", "f": cursorPosition(params)
        case "I": cursorForwardTab(params)
        case "J": eraseInDisplay(params, false)
        case "K": eraseInLine(params, false)
        case "L": insertLines(params)
        case "M": deleteLines(params)
        case "P": deleteChars(params)
        case "S": scrollUp(params)
        case "T": scrollDown(params)
        case "X": eraseChars(params)
        case "Z": cursorBackwardTab(params)
        case "b": repeatPrecedingCharacter(params)
        case "c": sendDeviceAttributesPrimary(params)
        case "d": linePosAbsolute(params)
        case "e": vPositionRelative(params)
        case "g": tabClear(params)
        case "h": setMode(params, true)
        case "l": setMode(params, false)
        case "m": charAttributes(params)
        case "n": deviceStatus(params)
        case "r": setScrollRegion(params)
        case "s": saveCursor()
        case "u": restoreCursor()
        // t（窗口操作）要 windowOptions 放行，默认一项都不放行
        default: break
        }
    }

    private func dispatchPrivateCsi(_ final: Unicode.Scalar, _ params: Params) {
        switch final {
        case "J": eraseInDisplay(params, true)
        case "K": eraseInLine(params, true)
        case "h": setModePrivate(params)
        case "l": resetModePrivate(params)
        case "n": deviceStatusPrivate(params)
        default: break
        }
    }

    func dispatchEsc(_ ident: UInt32) {
        let final = Unicode.Scalar(UInt8(truncatingIfNeeded: ident))
        switch ident >> 8 {
        case 0: dispatchPlainEsc(final)
        case 0x23:                                                      // ESC #
            if final == "8" { screenAlignmentPattern() }
        case 0x25:                                                      // ESC %
            if final == "@" || final == "G" { selectDefaultCharset() }
        case 0x28: selectCharset(0, final)                              // ESC (
        case 0x29, 0x2D: selectCharset(1, final)                        // ESC ) 和 ESC -
        case 0x2A, 0x2E: selectCharset(2, final)                        // ESC * 和 ESC .
        case 0x2B: selectCharset(3, final)                              // ESC +
        default: break
        }
    }

    private func dispatchPlainEsc(_ final: Unicode.Scalar) {
        switch final {
        case "7": saveCursor()
        case "8": restoreCursor()
        case "=": coreService.decPrivateModes.applicationKeypad = true
        case ">": coreService.decPrivateModes.applicationKeypad = false
        case "D": index()
        case "E": nextLine()
        case "H": tabSet()
        case "M": reverseIndex()
        case "c": fullReset()
        case "n", "}": charsetService.setgLevel(2)
        case "o", "|": charsetService.setgLevel(3)
        case "~": charsetService.setgLevel(1)
        // ESC \ 是 OSC / DCS 的结束符，单独出现时忽略
        default: break
        }
    }

    /// ESC c（RIS）
    private func fullReset() {
        parser.reset()
        onRequestReset?()
    }

    private func selectDefaultCharset() {
        charsetService.setgLevel(0)
        charsetService.setgCharset(0, DEFAULT_CHARSET)
    }

    private func selectCharset(_ g: Int, _ flag: Unicode.Scalar) {
        guard let charset = CHARSETS[Character(flag)] else { return }
        charsetService.setgCharset(g, charset)
    }

    /// 内置处理的 DCS：只有 DECRQSS（DCS $ q）
    static func handlesDcs(_ ident: UInt32) -> Bool {
        ident == 0x2471
    }

    func dispatchDcs(_ ident: UInt32, _ data: [UInt16]) {
        if InputHandler.handlesDcs(ident) { requestStatusString(data) }
    }
}
