/// 一次最多解码、解析这么多个 UTF-16 单元，大块输入切开处理
private let MAX_PARSEBUFFER_LENGTH = 131_072

/// 把解析出来的字符和序列落实到缓冲区与各项模式上（InputHandler）。
///
/// 各条序列的实现按类别分在 InputHandler+*.swift 里。原版的脏行跟踪、无障碍事件、日志在
/// headless 里没有任何可见效果，没有移植。
final class InputHandler {
    let bufferService: BufferService
    let charsetService: CharsetService
    let coreService: CoreService
    let optionsService: OptionsService
    let oscLinkService: OscLinkService
    let coreMouseService: CoreMouseService
    let unicodeService: UnicodeService
    let parser = EscapeSequenceParser()

    /// 正在用的缓冲区，切换时由 CoreTerminal 更新
    var activeBuffer: Buffer
    /// SGR 等设出来的当前样式
    var curAttrData = DEFAULT_ATTR_DATA

    var onRequestBell: (() -> Void)?
    var onRequestReset: (() -> Void)?
    var onCursorMove: (() -> Void)?
    var onLineFeed: (() -> Void)?
    var onTitleChange: ((String) -> Void)?
    var onColor: (([ColorRequest]) -> Void)?

    private var stringDecoder = StringToUtf32()
    private var parseBuffer = UnsafeMutableBufferPointer<UInt32>.allocate(capacity: 4096)

    init(_ bufferService: BufferService, _ charsetService: CharsetService, _ coreService: CoreService,
         _ optionsService: OptionsService, _ oscLinkService: OscLinkService,
         _ coreMouseService: CoreMouseService, _ unicodeService: UnicodeService) {
        self.bufferService = bufferService
        self.charsetService = charsetService
        self.coreService = coreService
        self.optionsService = optionsService
        self.oscLinkService = oscLinkService
        self.coreMouseService = coreMouseService
        self.unicodeService = unicodeService
        activeBuffer = bufferService.buffer
    }

    deinit {
        parseBuffer.deallocate()
    }

    // MARK: 解析入口

    /// 解析一段 JS 字符串。落单的高位代理项留到下一段再拼
    func parse(_ data: UnsafeBufferPointer<UInt16>) {
        notifyingCursorMove {
            var start = 0
            while start < data.count {
                let end = min(start + MAX_PARSEBUFFER_LENGTH, data.count)
                // 多留一格：上一段落单的代理项可能要多占一个位置
                reserveParseBuffer(end - start + 1)
                let decoded = parseBuffer.baseAddress!
                let length = stringDecoder.decode(UnsafeBufferPointer(rebasing: data[start..<end]), decoded)
                parser.parse(decoded, length, self)
                start = end
            }
        }
    }

    /// 解析一段已经解码的码点，效果等于把它们拼成 JS 字符串再走上面那条路
    func parse(_ data: UnsafeBufferPointer<UInt32>) {
        // 只有代理项和 U+FEFF 需要解码器特殊对待，没有它们就不必绕一圈
        let needsDecoder = stringDecoder.hasInterim
            || data.contains { $0 == 0xFEFF || $0 & 0xFFFF_F800 == 0xD800 }
        if needsDecoder {
            var units: [UInt16] = []
            if let base = data.baseAddress {
                units.append(codePoints: base, 0, data.count)
            }
            units.withUnsafeBufferPointer(parse)
            return
        }
        notifyingCursorMove {
            guard let base = data.baseAddress else { return }
            var start = 0
            // 切在和上面同样的地方：切口两边各算一次打印，头尾的宽字符修补看得出来
            if data.count > MAX_PARSEBUFFER_LENGTH / 2 {
                var units = 0
                for i in data.indices {
                    units += data[i] > 0xFFFF ? 2 : 1
                    if units > MAX_PARSEBUFFER_LENGTH {
                        parser.parse(base + start, i - start, self)
                        start = i
                        units -= MAX_PARSEBUFFER_LENGTH
                    }
                }
            }
            parser.parse(base + start, data.count - start, self)
        }
    }

    private func notifyingCursorMove(_ parse: () -> Void) {
        let cursorStartX = activeBuffer.x
        let cursorStartY = activeBuffer.y
        parse()
        if activeBuffer.x != cursorStartX || activeBuffer.y != cursorStartY {
            onCursorMove?()
        }
    }

    private func reserveParseBuffer(_ count: Int) {
        if parseBuffer.count >= count { return }
        parseBuffer.deallocate()
        parseBuffer = .allocate(capacity: count)
    }

    // MARK: 取当前位置的行与填充格

    /// 光标所在行
    var cursorLine: BufferLine? {
        activeBuffer.lines.get(activeBuffer.ybase + activeBuffer.y)
    }

    /// 擦除用的样式：只带当前背景色
    var eraseAttrData: AttributeData {
        AttributeData(bg: curAttrData.bg & 0x3FF_FFFF)
    }

    /// 擦除用的空格子
    var eraseCell: CellData {
        activeBuffer.getNullCell(eraseAttrData)
    }

    // MARK: 打印

    /// 把 [start, end) 的可打印字符写到光标处，整段连写 times 遍。
    ///
    /// 连写不能拆成几次调用：头尾各有一次宽字符修补，中途多修一次，不折行时行尾的结果就变了
    func print(_ data: UnsafePointer<UInt32>, _ start: Int, _ end: Int, times: Int = 1) {
        let buffer = activeBuffer
        guard var bufferRow = cursorLine else { return }
        let charset = charsetService.charset
        let cols = bufferService.cols
        let wraparoundMode = coreService.decPrivateModes.wraparound
        let insertMode = coreService.modes.insertMode
        let curAttr = curAttrData
        let currentLinkId = curAttr.extended.urlId
        let provider = unicodeService.activeProvider
        /// ASCII 不转换、不挤开后面的字时，整段直接写
        let canWriteAsciiRuns = charset == nil && !insertMode

        // 每行第一个字符时登记一次就够，登记本身是幂等的
        var needsLinkLine = currentLinkId != 0
        var precedingJoinState = parser.precedingJoinState
        var x = buffer.x

        // 从宽字符的后半格开始写：前半格也不成立了
        if x != 0 && bufferRow.getWidth(x - 1) == 2 {
            bufferRow.setCellFromCodepoint(x - 1, 0, 1, curAttr)
        }

        for _ in 0..<times {
            var pos = start
            while pos < end {
                if needsLinkLine {
                    needsLinkLine = false
                    oscLinkService.addLineToLink(currentLinkId, buffer.ybase + buffer.y)
                }

                var code = data[pos]
                if code < 127 {
                    if canWriteAsciiRuns && x < cols {
                        let limit = min(end, pos + cols - x)
                        var runEnd = pos + 1
                        while runEnd < limit && data[runEnd] < 127 {
                            runEnd += 1
                        }
                        bufferRow.setNarrowCells(x, data + pos, runEnd - pos, curAttr)
                        x += runEnd - pos
                        pos = runEnd
                        precedingJoinState = provider.charProperties(data[pos - 1], 0)
                        continue
                    }
                    if let charset {
                        code = charset.translate(code)
                    }
                }
                pos += 1

                let currentInfo = provider.charProperties(code, precedingJoinState)
                let chWidth = Int(UnicodeService.extractWidth(currentInfo))
                let shouldJoin = UnicodeService.extractShouldJoin(currentInfo)
                let oldWidth = shouldJoin ? Int(UnicodeService.extractWidth(precedingJoinState)) : 0
                // 前一个字没写进去，要并给它的也不要
                let isDropped = shouldJoin && precedingJoinState & UnicodeService.dropped != 0
                precedingJoinState = currentInfo | (isDropped ? UnicodeService.dropped : 0)
                if isDropped { continue }

                // 这一行放不下了
                if x + chWidth - oldWidth > cols {
                    if wraparoundMode {
                        let oldRow = bufferRow
                        var oldCol = x - oldWidth
                        x = oldWidth
                        buffer.x = x
                        guard let nextRow = wrapToNextLine() else { return }
                        bufferRow = nextRow
                        needsLinkLine = currentLinkId != 0
                        // 后来的组合字符把前一个字从 1 列撑成 2 列：连同前一个字一起搬到下一行
                        if oldWidth > 0 {
                            bufferRow.copyCellsFrom(oldRow, oldCol, 0, oldWidth, false)
                        }
                        while oldCol < cols {
                            oldRow.setCellFromCodepoint(oldCol, 0, 1, curAttr)
                            oldCol += 1
                        }
                    } else {
                        x = cols - 1
                        if chWidth == 2 {
                            // 原版不记这个，后面的会并到更前面那个字上
                            if provider.joinsEmoji { precedingJoinState |= UnicodeService.dropped }
                            continue
                        }
                    }
                }

                // 组合字符叠到前一个字上；前一格宽 0 说明是宽字符的后半格，得退两格
                if shouldJoin && x != 0 {
                    if insertMode && chWidth > oldWidth { bufferRow.insertCells(x, chWidth - oldWidth, buffer.getNullCell(curAttr)) }
                    let offset = bufferRow.getWidth(x - 1) != 0 ? 1 : 2
                    bufferRow.addCodepointToCell(x - offset, code, UInt32(chWidth))
                    for _ in 0..<(chWidth - oldWidth) {
                        bufferRow.setCellFromCodepoint(x, 0, 0, curAttr)
                        x += 1
                    }
                    continue
                }

                if insertMode {
                    bufferRow.insertCells(x, chWidth - oldWidth, buffer.getNullCell(curAttr))
                    // 末格只容得下单宽字符，被挤到那里的宽字符就没了
                    if bufferRow.getWidth(cols - 1) == 2 {
                        bufferRow.setCellFromCodepoint(cols - 1, NULL_CELL_CODE, NULL_CELL_WIDTH, curAttr)
                    }
                }

                bufferRow.setCellFromCodepoint(x, code, UInt32(chWidth), curAttr)
                x += 1
                // 宽字符的后半格：没有内容，宽度记 0
                if chWidth == 2 {
                    bufferRow.setCellFromCodepoint(x, 0, 0, curAttr)
                    x += 1
                }
            }
        }

        buffer.x = x
        parser.precedingJoinState = precedingJoinState

        // 写到宽字符的前半格为止：剩下的后半格清成空格子
        if x < cols && bufferRow.getWidth(x) == 0 && !bufferRow.hasContent(x) {
            bufferRow.setCellFromCodepoint(x, 0, 1, curAttr)
        }
    }

    /// 自动折行：光标下移一行（必要时滚动），把新行标成软折行，返回它
    private func wrapToNextLine() -> BufferLine? {
        let buffer = activeBuffer
        buffer.y += 1
        if buffer.y == buffer.scrollBottom + 1 {
            buffer.y -= 1
            bufferService.scroll(eraseAttrData, true)
        } else {
            if buffer.y >= bufferService.rows {
                buffer.y = bufferService.rows - 1
            }
            cursorLine?.isWrapped = true
        }
        return cursorLine
    }

    // MARK: 控制字符

    /// C0 / C1 控制字符。没列出来的忽略
    func execute(_ code: UInt32) {
        switch code {
        case 0x07: onRequestBell?()                 // BEL
        case 0x08: backspace()                      // BS
        case 0x09: tab()                            // HT
        case 0x0A, 0x0B, 0x0C: lineFeed()           // LF VT FF
        case 0x0D: activeBuffer.x = 0               // CR
        case 0x0E: charsetService.setgLevel(1)      // SO
        case 0x0F: charsetService.setgLevel(0)      // SI
        case 0x84: index()                          // IND
        case 0x85: nextLine()                       // NEL
        case 0x88: tabSet()                         // HTS
        default: break
        }
    }

    private func lineFeed() {
        let buffer = activeBuffer
        if optionsService.rawOptions.convertEol {
            buffer.x = 0
        }
        buffer.y += 1
        if buffer.y == buffer.scrollBottom + 1 {
            buffer.y -= 1
            bufferService.scroll(eraseAttrData)
        } else if buffer.y >= bufferService.rows {
            buffer.y = bufferService.rows - 1
        } else {
            // 明确换行到的行不再是上一行的延续
            cursorLine?.isWrapped = false
        }
        // 写满一行后停在行尾外的光标收回来，免得下一个字符又折一次行
        if buffer.x >= bufferService.cols {
            buffer.x -= 1
        }
        onLineFeed?()
    }

    private func backspace() {
        let buffer = activeBuffer
        guard coreService.decPrivateModes.reverseWraparound else {
            restrictCursor()
            if buffer.x > 0 {
                buffer.x -= 1
            }
            return
        }

        // 反向折行时光标可以停在 x == cols，这样退格才够得着末格
        restrictCursor(bufferService.cols)
        if buffer.x > 0 {
            buffer.x -= 1
        } else if buffer.y > buffer.scrollTop && buffer.y <= buffer.scrollBottom,
                  let line = cursorLine, line.isWrapped {
            // 只退回软折行，不出滚动区
            line.isWrapped = false
            buffer.y -= 1
            buffer.x = bufferService.cols - 1
            // 末格空着说明是宽字符放不下提前折的行，再退一格
            if let previousLine = cursorLine, previousLine.hasWidth(buffer.x), !previousLine.hasContent(buffer.x) {
                buffer.x -= 1
            }
        }
        restrictCursor()
    }

    private func tab() {
        if activeBuffer.x >= bufferService.cols { return }
        activeBuffer.x = activeBuffer.nextStop()
    }

    // MARK: 复位

    /// 终端复位时调用
    func reset() {
        curAttrData = DEFAULT_ATTR_DATA
    }
}
