// 光标移动与制表位

extension InputHandler {
    /// 把光标收回允许的范围。原点模式下是滚动区，否则是整个屏幕
    func restrictCursor(_ maxCol: Int? = nil) {
        let buffer = activeBuffer
        buffer.x = min(maxCol ?? bufferService.cols - 1, max(0, buffer.x))
        if coreService.decPrivateModes.origin {
            buffer.y = min(buffer.scrollBottom, max(buffer.scrollTop, buffer.y))
        } else {
            buffer.y = min(bufferService.rows - 1, max(0, buffer.y))
        }
    }

    func setCursor(_ x: Int, _ y: Int) {
        let buffer = activeBuffer
        buffer.x = x
        buffer.y = coreService.decPrivateModes.origin ? buffer.scrollTop + y : y
        restrictCursor()
    }

    /// 相对移动。原点模式下 y 已经包含 scrollTop，setCursor 会再加一次 —— 原版的毛病，照搬
    func moveCursor(_ x: Int, _ y: Int) {
        restrictCursor()
        setCursor(activeBuffer.x + x, activeBuffer.y + y)
    }

    /// CSI Ps A：上移，到滚动区顶端为止
    func cursorUp(_ params: Params) {
        let diffToTop = activeBuffer.y - activeBuffer.scrollTop
        let count = params.orOne(0)
        moveCursor(0, -(diffToTop >= 0 ? min(diffToTop, count) : count))
    }

    /// CSI Ps B：下移，到滚动区底端为止
    func cursorDown(_ params: Params) {
        let diffToBottom = activeBuffer.scrollBottom - activeBuffer.y
        let count = params.orOne(0)
        moveCursor(0, diffToBottom >= 0 ? min(diffToBottom, count) : count)
    }

    /// CSI Ps C / CSI Ps a
    func cursorForward(_ params: Params) {
        moveCursor(params.orOne(0), 0)
    }

    /// CSI Ps D
    func cursorBackward(_ params: Params) {
        moveCursor(-params.orOne(0), 0)
    }

    /// CSI Ps E
    func cursorNextLine(_ params: Params) {
        cursorDown(params)
        activeBuffer.x = 0
    }

    /// CSI Ps F
    func cursorPrecedingLine(_ params: Params) {
        cursorUp(params)
        activeBuffer.x = 0
    }

    /// CSI Ps G / CSI Ps `
    func cursorCharAbsolute(_ params: Params) {
        setCursor(params.orOne(0) - 1, activeBuffer.y)
    }

    /// CSI Ps ; Ps H / CSI Ps ; Ps f
    func cursorPosition(_ params: Params) {
        setCursor(params.length >= 2 ? params.orOne(1) - 1 : 0, params.orOne(0) - 1)
    }

    /// CSI Ps d
    func linePosAbsolute(_ params: Params) {
        setCursor(activeBuffer.x, params.orOne(0) - 1)
    }

    /// CSI Ps e
    func vPositionRelative(_ params: Params) {
        moveCursor(0, params.orOne(0))
    }

    /// CSI Ps g：0 清当前列的制表位，3 全清
    func tabClear(_ params: Params) {
        switch params[0] {
        case 0: activeBuffer.tabs[activeBuffer.x] = false
        case 3: activeBuffer.tabs = TabStops()
        default: break
        }
    }

    /// CSI Ps I
    func cursorForwardTab(_ params: Params) {
        let buffer = activeBuffer
        if buffer.x >= bufferService.cols { return }
        // 跳到行尾就不再动，次数再多也一样
        for _ in 0..<min(params.orOne(0), bufferService.cols) {
            buffer.x = buffer.nextStop()
        }
    }

    /// CSI Ps Z
    func cursorBackwardTab(_ params: Params) {
        let buffer = activeBuffer
        if buffer.x >= bufferService.cols { return }
        for _ in 0..<min(params.orOne(0), bufferService.cols) {
            buffer.x = buffer.prevStop()
        }
    }

    /// ESC H / HTS：在光标处设制表位
    func tabSet() {
        activeBuffer.tabs[activeBuffer.x] = true
    }
}
