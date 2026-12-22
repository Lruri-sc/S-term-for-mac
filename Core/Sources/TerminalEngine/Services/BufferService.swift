/// 宽字符要占两列，再窄就没法正常工作
let MINIMUM_COLS = 2
let MINIMUM_ROWS = 1

/// 终端尺寸、两个缓冲区，以及往上滚一行（BufferService）
final class BufferService {
    let buffers: BufferSet
    /// 正在用的缓冲区
    var buffer: Buffer { buffers.active }
    /// 视口位置变了，参数是新的 ydisp
    var onScroll: ((Int) -> Void)?

    private let size: TerminalSize
    /// 用户往上翻了历史，新输出不带着视口走
    private var isUserScrolling = false
    /// 新空行的模板，省得每次滚动都重新构造
    private var cachedBlankLine: BufferLine?

    init(_ optionsService: OptionsService) {
        size = TerminalSize(max(optionsService.rawOptions.cols, MINIMUM_COLS),
                            max(optionsService.rawOptions.rows, MINIMUM_ROWS))
        let buffers = BufferSet(optionsService, size)
        self.buffers = buffers
        optionsService.onScrollbackChange = { [unowned buffers, size] in buffers.resize(size.cols, size.rows) }
    }

    var cols: Int { size.cols }
    var rows: Int { size.rows }

    func resize(_ cols: Int, _ rows: Int) {
        size.cols = cols
        size.rows = rows
        buffers.resize(cols, rows)
    }

    func reset() {
        buffers.reset()
        isUserScrolling = false
    }

    /// 滚动区整体上移一行，底部补一行空行。滚动区顶到屏幕顶端时，移出去的行进历史
    func scroll(_ eraseAttr: AttributeData, _ isWrapped: Bool = false) {
        let buffer = buffer
        let lines = buffer.lines
        let newLine = blankLine(eraseAttr, isWrapped)

        let topRow = buffer.ybase + buffer.scrollTop
        let bottomRow = buffer.ybase + buffer.scrollBottom

        if buffer.scrollTop == 0 {
            let willBufferBeTrimmed = lines.isFull

            if bottomRow == lines.length - 1 {
                if willBufferBeTrimmed {
                    lines.recycle()?.copyFrom(newLine)
                } else {
                    lines.push(newLine.clone())
                }
            } else {
                lines.splice(bottomRow + 1, 0, newLine.clone())
            }

            if !willBufferBeTrimmed {
                buffer.ybase += 1
                if !isUserScrolling {
                    buffer.ydisp += 1
                }
            } else if isUserScrolling {
                // 头上裁掉了一行，跟着退一行，用户看到的内容才不动
                buffer.ydisp = max(buffer.ydisp - 1, 0)
            }
        } else {
            let scrollRegionHeight = bottomRow - topRow + 1
            lines.shiftElements(topRow + 1, scrollRegionHeight - 1, -1)
            lines.set(bottomRow, newLine.clone())
        }

        if !isUserScrolling {
            buffer.ydisp = buffer.ybase
        }
        onScroll?(buffer.ydisp)
    }

    private func blankLine(_ eraseAttr: AttributeData, _ isWrapped: Bool) -> BufferLine {
        if let cached = cachedBlankLine, cached.length == cols,
           cached.getFg(0) == eraseAttr.fg, cached.getBg(0) == eraseAttr.bg {
            cached.isWrapped = isWrapped
            return cached
        }
        let newLine = buffer.getBlankLine(eraseAttr, isWrapped)
        cachedBlankLine = newLine
        return newLine
    }

    /// 视口往下（负数往上）移动几行
    func scrollLines(_ disp: Int) {
        let buffer = buffer
        if disp < 0 {
            if buffer.ydisp == 0 { return }
            isUserScrolling = true
        } else if disp + buffer.ydisp >= buffer.ybase {
            isUserScrolling = false
        }

        let oldYdisp = buffer.ydisp
        buffer.ydisp = max(min(buffer.ydisp + disp, buffer.ybase), 0)
        if oldYdisp != buffer.ydisp {
            onScroll?(buffer.ydisp)
        }
    }
}
