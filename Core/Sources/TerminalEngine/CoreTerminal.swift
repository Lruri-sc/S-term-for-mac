/// 引擎的装配处（common/CoreTerminal + headless/Terminal）：建好各项服务、接上事件、实现整机操作。
/// 上层一般用 `Terminal`，只有要直接动缓冲区时才用到这里。
public final class CoreTerminal {
    let optionsService: OptionsService
    let bufferService: BufferService
    let coreService = CoreService()
    let coreMouseService = CoreMouseService()
    let charsetService = CharsetService()
    let unicodeService = UnicodeService()
    let oscLinkService: OscLinkService
    let inputHandler: InputHandler
    let writeBuffer: WriteBuffer

    /// 切换缓冲区，以及复位换掉缓冲区之后
    var onBufferActivate: ((Buffer) -> Void)?

    init(cols: Int, rows: Int, scrollback: Int) {
        optionsService = OptionsService(cols: cols, rows: rows, scrollback: scrollback)
        bufferService = BufferService(optionsService)
        oscLinkService = OscLinkService(bufferService)
        inputHandler = InputHandler(bufferService, charsetService, coreService, optionsService, oscLinkService,
                                    coreMouseService, unicodeService)
        writeBuffer = WriteBuffer(inputHandler)

        inputHandler.onRequestReset = { [unowned self] in reset() }
        bufferService.buffers.onBufferActivate = { [unowned self] activeBuffer in
            bufferService.onScroll?(activeBuffer.ydisp)
            inputHandler.activeBuffer = activeBuffer
            onBufferActivate?(activeBuffer)
        }
    }

    /// 正在用的缓冲区
    public var buffer: Buffer { bufferService.buffer }

    func resize(_ cols: Int, _ rows: Int) {
        // 先比较再夹取：传进来的尺寸太小时，即使夹取后没变也照样走一遍
        if cols == bufferService.cols && rows == bufferService.rows { return }
        bufferService.resize(max(cols, MINIMUM_COLS), max(rows, MINIMUM_ROWS))
    }

    /// 清空屏幕和历史，光标所在行挪到第一行保留。没有历史、光标又在第一行时什么都不做 —— 哪怕下面有内容
    func clear() {
        let buffer = buffer
        if buffer.ybase == 0 && buffer.y == 0 { return }
        buffer.lines.set(0, buffer.lines.get(buffer.ybase + buffer.y))
        buffer.lines.length = 1
        buffer.ydisp = 0
        buffer.ybase = 0
        buffer.y = 0
        for _ in 1..<bufferService.rows {
            buffer.lines.push(buffer.getBlankLine())
        }
        bufferService.onScroll?(buffer.ydisp)
    }

    /// 换掉两个缓冲区，各项模式回到初始值。DECSET 12、SM 20 改掉的选项，光标是否隐藏，链接登记都不动
    func reset() {
        inputHandler.reset()
        bufferService.reset()
        charsetService.reset()
        coreService.reset()
        coreMouseService.reset()
    }
}
