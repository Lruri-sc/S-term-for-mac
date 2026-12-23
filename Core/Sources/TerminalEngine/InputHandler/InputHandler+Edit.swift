// 插入 / 删除字符与行、滚动、索引、重复打印

extension InputHandler {
    private var isCursorOutsideScrollRegion: Bool {
        activeBuffer.y > activeBuffer.scrollBottom || activeBuffer.y < activeBuffer.scrollTop
    }

    /// CSI Ps L。新行和被挤掉的行都只在滚动区内
    func insertLines(_ params: Params) {
        restrictCursor()
        if isCursorOutsideScrollRegion { return }
        let buffer = activeBuffer
        let row = buffer.ybase + buffer.y
        let bottomRow = buffer.ybase + buffer.scrollBottom
        // 次数超过区域高度之后内容不再变化，夹住免得天文数字的参数把界面卡死
        for _ in 0..<min(params.orOne(0), bottomRow - row + 1) {
            buffer.lines.splice(bottomRow, 1)
            buffer.lines.splice(row, 0, buffer.getBlankLine(eraseAttrData))
        }
        buffer.x = 0
    }

    /// CSI Ps M
    func deleteLines(_ params: Params) {
        restrictCursor()
        if isCursorOutsideScrollRegion { return }
        let buffer = activeBuffer
        let row = buffer.ybase + buffer.y
        let bottomRow = buffer.ybase + buffer.scrollBottom
        for _ in 0..<min(params.orOne(0), bottomRow - row + 1) {
            buffer.lines.splice(row, 1)
            buffer.lines.splice(bottomRow, 0, buffer.getBlankLine(eraseAttrData))
        }
        buffer.x = 0
    }

    /// CSI Ps S：滚动区上移，移出去的行不进历史
    func scrollUp(_ params: Params) {
        let buffer = activeBuffer
        let topRow = buffer.ybase + buffer.scrollTop
        let bottomRow = buffer.ybase + buffer.scrollBottom
        for _ in 0..<min(params.orOne(0), bottomRow - topRow + 1) {
            buffer.lines.splice(topRow, 1)
            buffer.lines.splice(bottomRow, 0, buffer.getBlankLine(eraseAttrData))
        }
    }

    /// CSI Ps T：滚动区下移。补进来的行用默认样式而不是当前背景色，和 scrollUp 不对称，原版如此
    func scrollDown(_ params: Params) {
        let buffer = activeBuffer
        let topRow = buffer.ybase + buffer.scrollTop
        let bottomRow = buffer.ybase + buffer.scrollBottom
        for _ in 0..<min(params.orOne(0), bottomRow - topRow + 1) {
            buffer.lines.splice(bottomRow, 1)
            buffer.lines.splice(topRow, 0, buffer.getBlankLine(DEFAULT_ATTR_DATA))
        }
    }

    /// CSI Ps @
    func insertChars(_ params: Params) {
        restrictCursor()
        cursorLine?.insertCells(activeBuffer.x, params.orOne(0), eraseCell)
    }

    /// CSI Ps P
    func deleteChars(_ params: Params) {
        restrictCursor()
        cursorLine?.deleteCells(activeBuffer.x, params.orOne(0), eraseCell)
    }

    /// CSI Ps SP @：滚动区整体左移
    func scrollLeft(_ params: Params) {
        editScrollRegion { $0.deleteCells(0, params.orOne(0), eraseCell) }
    }

    /// CSI Ps SP A：滚动区整体右移
    func scrollRight(_ params: Params) {
        editScrollRegion { $0.insertCells(0, params.orOne(0), eraseCell) }
    }

    /// CSI Ps ' }：滚动区每一行都在光标列插入
    func insertColumns(_ params: Params) {
        editScrollRegion { $0.insertCells(activeBuffer.x, params.orOne(0), eraseCell) }
    }

    /// CSI Ps ' ~：滚动区每一行都从光标列删除
    func deleteColumns(_ params: Params) {
        editScrollRegion { $0.deleteCells(activeBuffer.x, params.orOne(0), eraseCell) }
    }

    private func editScrollRegion(_ edit: (BufferLine) -> Void) {
        if isCursorOutsideScrollRegion { return }
        let buffer = activeBuffer
        for y in buffer.scrollTop...buffer.scrollBottom {
            guard let line = buffer.lines.get(buffer.ybase + y) else { continue }
            edit(line)
            line.isWrapped = false
        }
    }

    /// ESC D / IND：下移一行，到滚动区底端就滚动
    func index() {
        let buffer = activeBuffer
        restrictCursor()
        buffer.y += 1
        if buffer.y == buffer.scrollBottom + 1 {
            buffer.y -= 1
            bufferService.scroll(eraseAttrData)
        } else if buffer.y >= bufferService.rows {
            buffer.y = bufferService.rows - 1
        }
        restrictCursor()
    }

    /// ESC E / NEL
    func nextLine() {
        activeBuffer.x = 0
        index()
    }

    /// ESC M：上移一行，到滚动区顶端就反向滚动
    func reverseIndex() {
        let buffer = activeBuffer
        restrictCursor()
        if buffer.y == buffer.scrollTop {
            let scrollRegionHeight = buffer.scrollBottom - buffer.scrollTop
            let row = buffer.ybase + buffer.y
            buffer.lines.shiftElements(row, scrollRegionHeight, 1)
            buffer.lines.set(row, buffer.getBlankLine(eraseAttrData))
        } else {
            buffer.y -= 1
            restrictCursor()
        }
    }

    /// CSI Ps b：把刚打印的那个字符（连同叠在上面的组合字符）再打印几次
    func repeatPrecedingCharacter(_ params: Params) {
        let joinState = parser.precedingJoinState
        if joinState == 0 { return }
        guard let line = cursorLine else { return }
        let width = Int(UnicodeService.extractWidth(joinState))
        let text = line.getCodePoints(activeBuffer.x - width)
        if text.isEmpty { return }

        // 次数由程序给，最大能到 2^31 - 1，照做要卡十几秒。屏幕和历史都写满之后，多打几整行内容也不变，只留余数
        let perRow = max(1, bufferService.cols / max(1, width))
        let full = perRow * (bufferService.rows + optionsService.rawOptions.scrollback + 2)
        var times = params.orOne(0)
        if times > full { times = full + (times - full) % perRow }
        text.withUnsafeBufferPointer { print($0.baseAddress!, 0, text.count, times: times) }
    }

    /// ESC # 8（DECALN）：满屏的 E
    func screenAlignmentPattern() {
        let cell = CellData(content: 0x45 | 1 << Content.WIDTH_SHIFT, fg: curAttrData.fg, bg: curAttrData.bg)
        setCursor(0, 0)
        for yOffset in 0..<bufferService.rows {
            // 原点模式下 y 从滚动区顶端算起，会有几行落在屏幕外，原版照样去填
            guard let line = activeBuffer.lines.get(activeBuffer.ybase + activeBuffer.y + yOffset) else { continue }
            line.fill(cell)
            line.isWrapped = false
        }
        setCursor(0, 0)
    }
}
