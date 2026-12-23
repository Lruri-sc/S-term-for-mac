// 擦除，以及擦除保护（DECSCA）

extension InputHandler {
    /// CSI Ps " q：之后写的字受不受选择性擦除（CSI ? J / CSI ? K）保护
    func selectProtected(_ params: Params) {
        switch params[0] {
        case 1: curAttrData.bg |= BgFlags.PROTECTED
        case 0, 2: curAttrData.bg &= ~BgFlags.PROTECTED
        default: break
        }
    }

    private func eraseInBufferLine(_ y: Int, _ start: Int, _ end: Int, clearWrap: Bool, _ respectProtect: Bool) {
        guard let line = activeBuffer.lines.get(activeBuffer.ybase + y) else { return }
        line.replaceCells(start, end, eraseCell, respectProtect)
        if clearWrap {
            line.isWrapped = false
        }
    }

    private func resetBufferLine(_ y: Int, _ respectProtect: Bool) {
        let row = activeBuffer.ybase + y
        guard let line = activeBuffer.lines.get(row) else { return }
        line.fill(eraseCell, respectProtect)
        activeBuffer.markers.remove(row..<row + 1)
        line.isWrapped = false
    }

    /// CSI Ps J：0 光标到屏尾，1 屏首到光标，2 整屏，3 清掉历史
    func eraseInDisplay(_ params: Params, _ respectProtect: Bool) {
        let buffer = activeBuffer
        let cols = bufferService.cols
        let rows = bufferService.rows
        restrictCursor(cols)
        switch params[0] {
        case 0:
            eraseInBufferLine(buffer.y, buffer.x, cols, clearWrap: buffer.x == 0, respectProtect)
            for y in (buffer.y + 1)..<max(rows, buffer.y + 1) {
                resetBufferLine(y, respectProtect)
            }
        case 1:
            eraseInBufferLine(buffer.y, 0, buffer.x + 1, clearWrap: true, respectProtect)
            if buffer.x + 1 >= cols {
                // 整行都擦了，下一行不再是它的延续。原版这里漏加 ybase，有历史时改到的是历史里的行；
                // 没有那一行时原版抛异常、终端从此卡死，这里跳过
                buffer.lines.get(buffer.y + 1)?.isWrapped = false
            }
            for y in (0..<buffer.y).reversed() {
                resetBufferLine(y, respectProtect)
            }
        case 2:
            for y in (0..<rows).reversed() {
                resetBufferLine(y, respectProtect)
            }
        case 3:
            let scrollBackSize = buffer.lines.length - rows
            if scrollBackSize > 0 {
                buffer.lines.trimStart(scrollBackSize)
                buffer.ybase = max(buffer.ybase - scrollBackSize, 0)
                buffer.ydisp = max(buffer.ydisp - scrollBackSize, 0)
            }
        default:
            break
        }
    }

    /// CSI Ps K：0 光标到行尾，1 行首到光标，2 整行
    func eraseInLine(_ params: Params, _ respectProtect: Bool) {
        let buffer = activeBuffer
        let cols = bufferService.cols
        restrictCursor(cols)
        switch params[0] {
        case 0: eraseInBufferLine(buffer.y, buffer.x, cols, clearWrap: buffer.x == 0, respectProtect)
        case 1: eraseInBufferLine(buffer.y, 0, buffer.x + 1, clearWrap: false, respectProtect)
        case 2: eraseInBufferLine(buffer.y, 0, cols, clearWrap: true, respectProtect)
        default: break
        }
    }

    /// CSI Ps X：从光标起擦掉几格，不移动后面的内容
    func eraseChars(_ params: Params) {
        restrictCursor()
        cursorLine?.replaceCells(activeBuffer.x, activeBuffer.x + params.orOne(0), eraseCell)
    }
}
