// 模式开关、滚动区、光标的保存与恢复、软复位

extension InputHandler {
    /// CSI Pm h / CSI Pm l
    func setMode(_ params: Params, _ isSet: Bool) {
        for i in 0..<params.length {
            switch params[i] {
            case 4: coreService.modes.insertMode = isSet
            case 20: optionsService.rawOptions.convertEol = isSet
            default: break
            }
        }
    }

    /// CSI ? Pm h（DECSET）
    func setModePrivate(_ params: Params) {
        for i in 0..<params.length {
            switch params[i] {
            case 1: coreService.decPrivateModes.applicationCursorKeys = true
            case 2:
                for g in 0...3 {
                    charsetService.setgCharset(g, DEFAULT_CHARSET)
                }
            case 6:
                coreService.decPrivateModes.origin = true
                setCursor(0, 0)
            case 7: coreService.decPrivateModes.wraparound = true
            case 9: coreMouseService.activeProtocol = .X10
            case 12: optionsService.rawOptions.cursorBlink = true
            case 25: coreService.isCursorHidden = false
            case 45: coreService.decPrivateModes.reverseWraparound = true
            case 66: coreService.decPrivateModes.applicationKeypad = true
            case 1000: coreMouseService.activeProtocol = .VT200
            case 1002: coreMouseService.activeProtocol = .DRAG
            case 1003: coreMouseService.activeProtocol = .ANY
            case 1004: coreService.decPrivateModes.sendFocus = true
            case 1006: coreMouseService.activeEncoding = .SGR
            case 1016: coreMouseService.activeEncoding = .SGR_PIXELS
            case 1048: saveCursor()
            case 1049:
                saveCursor()
                bufferService.buffers.activateAltBuffer(eraseAttrData)
            case 47, 1047: bufferService.buffers.activateAltBuffer(eraseAttrData)
            case 2004: coreService.decPrivateModes.bracketedPasteMode = true
            case 2026: coreService.decPrivateModes.synchronizedOutput = true
            // 3（132 列）要 windowOptions 放行，默认不放行
            default: break
            }
        }
    }

    /// CSI ? Pm l（DECRST）
    func resetModePrivate(_ params: Params) {
        for i in 0..<params.length {
            switch params[i] {
            case 1: coreService.decPrivateModes.applicationCursorKeys = false
            case 6:
                coreService.decPrivateModes.origin = false
                setCursor(0, 0)
            case 7: coreService.decPrivateModes.wraparound = false
            case 9, 1000, 1002, 1003: coreMouseService.activeProtocol = .NONE
            case 12: optionsService.rawOptions.cursorBlink = false
            case 25: coreService.isCursorHidden = true
            case 45: coreService.decPrivateModes.reverseWraparound = false
            case 66: coreService.decPrivateModes.applicationKeypad = false
            case 1004: coreService.decPrivateModes.sendFocus = false
            case 1006, 1016: coreMouseService.activeEncoding = .DEFAULT
            case 1048: restoreCursor()
            case 1049:
                bufferService.buffers.activateNormalBuffer()
                restoreCursor()
            case 47, 1047: bufferService.buffers.activateNormalBuffer()
            case 2004: coreService.decPrivateModes.bracketedPasteMode = false
            case 2026: coreService.decPrivateModes.synchronizedOutput = false
            default: break
            }
        }
    }

    /// CSI Ps ; Ps r（DECSTBM）。范围不成立时忽略
    func setScrollRegion(_ params: Params) {
        let rows = bufferService.rows
        let top = params.orOne(0)
        var bottom = params.length < 2 ? 0 : params[1]
        if bottom == 0 || bottom > rows {
            bottom = rows
        }
        if bottom > top {
            activeBuffer.scrollTop = top - 1
            activeBuffer.scrollBottom = bottom - 1
            setCursor(0, 0)
        }
    }

    /// ESC 7 / CSI s
    func saveCursor() {
        let buffer = activeBuffer
        buffer.savedX = buffer.x
        buffer.savedY = buffer.ybase + buffer.y
        buffer.savedCurAttrData.fg = curAttrData.fg
        buffer.savedCurAttrData.bg = curAttrData.bg
        buffer.savedCharset = charsetService.charset
    }

    /// ESC 8 / CSI u。下划线样式、链接这些扩展属性不在保存之列
    func restoreCursor() {
        let buffer = activeBuffer
        buffer.x = buffer.savedX
        buffer.y = max(buffer.savedY - buffer.ybase, 0)
        curAttrData.fg = buffer.savedCurAttrData.fg
        curAttrData.bg = buffer.savedCurAttrData.bg
        charsetService.charset = buffer.savedCharset
        restrictCursor()
    }

    /// CSI ! p（DECSTR）
    func softReset() {
        let buffer = activeBuffer
        coreService.isCursorHidden = false
        buffer.scrollTop = 0
        buffer.scrollBottom = bufferService.rows - 1
        curAttrData = DEFAULT_ATTR_DATA
        coreService.reset()
        charsetService.reset()

        buffer.savedX = 0
        buffer.savedY = buffer.ybase
        buffer.savedCurAttrData = DEFAULT_ATTR_DATA
        buffer.savedCharset = charsetService.charset
    }

    /// CSI Ps SP q（DECSCUSR）
    func setCursorStyle(_ params: Params) {
        let param = params[0]
        if param == 0 {
            coreService.decPrivateModes.cursorStyle = nil
            coreService.decPrivateModes.cursorBlink = nil
            return
        }
        switch param {
        case 1, 2: coreService.decPrivateModes.cursorStyle = .block
        case 3, 4: coreService.decPrivateModes.cursorStyle = .underline
        case 5, 6: coreService.decPrivateModes.cursorStyle = .bar
        default: break
        }
        coreService.decPrivateModes.cursorBlink = param % 2 == 1
    }
}
