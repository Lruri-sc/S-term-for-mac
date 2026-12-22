/// 行数上限，2^32 - 1
let MAX_BUFFER_SIZE = 4_294_967_295

/// 终端当前的列数、行数，各缓冲区共用一份
final class TerminalSize {
    var cols: Int
    var rows: Int

    init(_ cols: Int, _ rows: Int) {
        self.cols = cols
        self.rows = rows
    }
}

/// 一个缓冲区（Buffer）：行内容、光标、滚动位置、制表位、保存的光标状态。
///
/// 坐标约定同原版：`y` 相对 `ybase`，`ybase + y` 是 `lines` 里的绝对行号。
public final class Buffer {
    /// 行内容，含历史
    public var lines: CircularList<BufferLine> { lineList }
    /// 不公开的理由同 BufferLine 的存储属性
    private var lineList: CircularList<BufferLine>
    /// 视口顶端的绝对行号
    var ydisp = 0
    /// 屏幕第一行的绝对行号
    var ybase = 0
    var y = 0
    /// 光标列。写满一行后停在 cols 上，下一个字符才折行
    var x = 0
    var scrollBottom: Int
    var scrollTop = 0
    var tabs = TabStops()
    /// 保存的光标行，绝对行号
    var savedY = 0
    var savedX = 0
    var savedCurAttrData = DEFAULT_ATTR_DATA
    var savedCharset: Charset? = DEFAULT_CHARSET
    private(set) var markers: [Marker] = []

    /// 从头上丢行时的通知
    var onTrim: ((Int) -> Void)?

    /// 自己的内容是按多大排的。改尺寸时终端尺寸先变，这两个等 resize 做完才跟上
    private var cols: Int
    private var rows: Int
    private let hasScrollback: Bool
    private let optionsService: OptionsService
    private let terminalSize: TerminalSize

    init(_ hasScrollback: Bool, _ optionsService: OptionsService, _ terminalSize: TerminalSize) {
        self.hasScrollback = hasScrollback
        self.optionsService = optionsService
        self.terminalSize = terminalSize
        cols = terminalSize.cols
        rows = terminalSize.rows
        scrollBottom = rows - 1
        lineList = CircularList(1)
        replaceLines()
        setupTabStops()
    }

    func getNullCell(_ attr: AttributeData = DEFAULT_ATTR_DATA) -> CellData {
        CellData(fg: attr.fg, bg: attr.bg, extended: attr.extended)
    }

    /// 新建一行默认样式的空行，列数取当前终端宽度
    public func getBlankLine() -> BufferLine {
        getBlankLine(DEFAULT_ATTR_DATA)
    }

    func getBlankLine(_ attr: AttributeData, _ isWrapped: Bool = false) -> BufferLine {
        BufferLine(terminalSize.cols, getNullCell(attr), isWrapped)
    }

    private func getCorrectBufferLength(_ rows: Int) -> Int {
        guard hasScrollback else { return rows }
        return min(rows + optionsService.rawOptions.scrollback, MAX_BUFFER_SIZE)
    }

    /// 换一张空的行列表
    private func replaceLines() {
        lineList = CircularList(getCorrectBufferLength(rows))
        lines.onTrim = { [unowned self] in handleTrim($0) }
        lines.onInsert = { [unowned self] in handleInsert($0, $1) }
        lines.onDelete = { [unowned self] in handleDelete($0, $1) }
    }

    /// 还没有内容时，用空行铺满一屏
    func fillViewportRows(_ fillAttr: AttributeData = DEFAULT_ATTR_DATA) {
        if lines.length != 0 { return }
        for _ in 0..<rows {
            lines.push(getBlankLine(fillAttr))
        }
    }

    /// 回到没有任何行的初始状态。保存的光标、样式、字符集不动
    func clear() {
        ydisp = 0
        ybase = 0
        y = 0
        x = 0
        replaceLines()
        scrollTop = 0
        scrollBottom = rows - 1
        setupTabStops()
    }

    // MARK: 改尺寸

    func resize(_ newCols: Int, _ newRows: Int) {
        let nullCell = getNullCell()

        // 先放宽上限，下面补行时才有地方放
        let newMaxLength = getCorrectBufferLength(newRows)
        if newMaxLength > lines.maxLength {
            lines.maxLength = newMaxLength
        }

        // 没有内容的缓冲区（没激活过的备用屏）只更新尺寸
        if lines.length > 0 {
            // 变宽时先加长每一行；变窄要等回流完再裁
            if cols < newCols {
                resizeLines(newCols, nullCell)
            }

            var addToY = 0
            if rows < newRows {
                for _ in rows..<newRows where lines.length < newRows + ybase {
                    if ybase > 0 && lines.length <= ybase + y + addToY + 1 {
                        // 光标下面没有空行，而上面还有历史：往下拉一行历史出来
                        ybase -= 1
                        addToY += 1
                        if ydisp > 0 {
                            ydisp -= 1
                        }
                    } else {
                        lines.push(BufferLine(newCols, nullCell))
                    }
                }
            } else {
                for _ in newRows..<rows where lines.length > newRows + ybase {
                    if lines.length > ybase + y + 1 {
                        // 光标下面的空行，直接去掉
                        lines.pop()
                    } else {
                        ybase += 1
                        ydisp += 1
                    }
                }
            }

            // 收紧上限放在调整之后，否则裁掉的是底下的内容
            if newMaxLength < lines.maxLength {
                let amountToTrim = lines.length - newMaxLength
                if amountToTrim > 0 {
                    lines.trimStart(amountToTrim)
                    ybase = max(ybase - amountToTrim, 0)
                    ydisp = max(ydisp - amountToTrim, 0)
                    savedY = max(savedY - amountToTrim, 0)
                }
                lines.maxLength = newMaxLength
            }

            x = min(x, newCols - 1)
            y = min(y, newRows - 1)
            if addToY != 0 {
                y += addToY
            }
            savedX = min(savedX, newCols - 1)

            scrollTop = 0
        }

        scrollBottom = newRows - 1

        // 只有带回滚的普通缓冲区回流；备用屏的行因此可能比列数长
        if hasScrollback {
            reflow(newCols, newRows)
            if cols > newCols {
                resizeLines(newCols, nullCell)
            }
        }

        cols = newCols
        rows = newRows
    }

    private func resizeLines(_ newCols: Int, _ nullCell: CellData) {
        for i in 0..<lines.length {
            lines.get(i)?.resize(newCols, nullCell)
        }
    }

    private func reflow(_ newCols: Int, _ newRows: Int) {
        if cols == newCols { return }
        if newCols > cols {
            reflowLarger(newCols, newRows)
        } else {
            reflowSmaller(newCols, newRows)
        }
    }

    private func reflowLarger(_ newCols: Int, _ newRows: Int) {
        let toRemove = reflowLargerGetLinesToRemove(lines, cols, newCols, ybase + y, getNullCell(),
                                                    optionsService.rawOptions.reflowCursorLine)
        if !toRemove.isEmpty {
            let newLayoutResult = reflowLargerCreateNewLayout(lines, toRemove)
            reflowLargerApplyNewLayout(lines, newLayoutResult.layout)
            reflowLargerAdjustViewport(newCols, newRows, newLayoutResult.countRemoved)
        }
    }

    private func reflowLargerAdjustViewport(_ newCols: Int, _ newRows: Int, _ countRemoved: Int) {
        let nullCell = getNullCell()
        for _ in 0..<countRemoved {
            if ybase == 0 {
                if y > 0 {
                    y -= 1
                }
                if lines.length < newRows {
                    lines.push(BufferLine(newCols, nullCell))
                }
            } else {
                if ydisp == ybase {
                    ydisp -= 1
                }
                ybase -= 1
            }
        }
        savedY = max(savedY - countRemoved, 0)
    }

    private func reflowSmaller(_ newCols: Int, _ newRows: Int) {
        let reflowCursorLine = optionsService.rawOptions.reflowCursorLine
        let nullCell = getNullCell()
        // 要插入的行先攒着，最后一次性挪位，避免逐次 splice 变成平方复杂度
        var toInsert: [(start: Int, newLines: [BufferLine])] = []
        var countToInsert = 0
        // 从后往前：前面的行很可能最后被裁掉
        var y = lines.length - 1
        while y >= 0 {
            defer { y -= 1 }

            guard var nextLine = lines.get(y) else { continue }
            if !nextLine.isWrapped && nextLine.getTrimmedLength() <= newCols {
                continue
            }

            // 收齐同一逻辑行的各段，y 退到第一段
            var wrappedLines = [nextLine]
            while nextLine.isWrapped && y > 0 {
                y -= 1
                guard let previousLine = lines.get(y) else { break }
                nextLine = previousLine
                wrappedLines.append(nextLine)
            }
            wrappedLines.reverse()

            if !reflowCursorLine {
                // 光标所在的逻辑行不动，留给前台程序自己重画
                let absoluteY = ybase + self.y
                if absoluteY >= y && absoluteY < y + wrappedLines.count {
                    continue
                }
            }

            let lastLineLength = wrappedLines[wrappedLines.count - 1].getTrimmedLength()
            let destLineLengths = reflowSmallerGetNewLineLengths(wrappedLines, cols, newCols)
            // 可能是 -1：软折行出来的最后一段是空的，变窄后反而用不着它
            let linesToAdd = destLineLengths.count - wrappedLines.count
            let trimmedLines: Int
            if ybase == 0 && self.y != lines.length - 1 {
                // 还没攒出历史
                trimmedLines = max(0, self.y - lines.maxLength + linesToAdd)
            } else {
                trimmedLines = max(0, lines.length - lines.maxLength + linesToAdd)
            }

            var srcLineIndex = wrappedLines.count - 1
            if linesToAdd > 0 {
                let newLines = (0..<linesToAdd).map { _ in getBlankLine(DEFAULT_ATTR_DATA, true) }
                toInsert.append((start: y + wrappedLines.count + countToInsert, newLines: newLines))
                countToInsert += newLines.count
                wrappedLines.append(contentsOf: newLines)
            }

            // 就地搬，所以从最后一格往前
            var destLineIndex = destLineLengths.count - 1
            var destCol = destLineIndex >= 0 ? destLineLengths[destLineIndex] : 0
            if destCol == 0 {
                destLineIndex -= 1
                destCol = destLineIndex >= 0 ? destLineLengths[destLineIndex] : 0
            }
            var srcCol = lastLineLength
            while srcLineIndex >= 0 && destLineIndex >= 0 {
                let cellsToCopy = min(srcCol, destCol)
                wrappedLines[destLineIndex].copyCellsFrom(wrappedLines[srcLineIndex], srcCol - cellsToCopy,
                                                          destCol - cellsToCopy, cellsToCopy, true)
                destCol -= cellsToCopy
                if destCol == 0 {
                    destLineIndex -= 1
                    destCol = destLineIndex >= 0 ? destLineLengths[destLineIndex] : 0
                }
                srcCol -= cellsToCopy
                if srcCol == 0 {
                    srcLineIndex -= 1
                    srcCol = getWrappedLineTrimmedLength(wrappedLines, max(srcLineIndex, 0), cols)
                }
            }

            // 宽字符挤到下一段时，这一段末尾空出来的一格
            for (line, destLineLength) in zip(wrappedLines, destLineLengths) where destLineLength < newCols {
                line.setCell(destLineLength, nullCell)
            }

            var viewportAdjustments = linesToAdd - trimmedLines
            while viewportAdjustments > 0 {
                viewportAdjustments -= 1
                if ybase == 0 {
                    if self.y < newRows - 1 {
                        self.y += 1
                        lines.pop()
                    } else {
                        ybase += 1
                        ydisp += 1
                    }
                } else if ybase < min(lines.maxLength, lines.length + countToInsert) - newRows {
                    if ybase == ydisp {
                        ydisp += 1
                    }
                    ybase += 1
                }
            }
            savedY = min(savedY + linesToAdd, ybase + newRows - 1)
        }

        if !toInsert.isEmpty {
            insertReflowedLines(toInsert, countToInsert)
        }
    }

    /// 把回流多出来的行一次性插进列表。toInsert 按位置从后往前排
    private func insertReflowedLines(_ toInsert: [(start: Int, newLines: [BufferLine])], _ countToInsert: Int) {
        // 插入事件记下来，最后倒着发，下标才对得上
        var insertEvents: [(index: Int, amount: Int)] = []

        let originalLinesLength = lines.length
        let originalLines = (0..<originalLinesLength).map { lines.get($0) }

        var originalLineIndex = originalLinesLength - 1
        var nextToInsertIndex = 0
        lines.length = min(lines.maxLength, lines.length + countToInsert)
        var countInsertedSoFar = 0
        var i = min(lines.maxLength - 1, originalLinesLength + countToInsert - 1)
        while i >= 0 {
            if nextToInsertIndex < toInsert.count
                && toInsert[nextToInsertIndex].start > originalLineIndex + countInsertedSoFar {
                let newLines = toInsert[nextToInsertIndex].newLines
                for newLine in newLines.reversed() {
                    // i 可能减到负数，此时按环形取模落到别的槽上，原版也没拦
                    lines.set(i, newLine)
                    i -= 1
                }
                insertEvents.append((index: originalLineIndex + 1, amount: newLines.count))
                countInsertedSoFar += newLines.count
                nextToInsertIndex += 1
            } else {
                lines.set(i, originalLineIndex >= 0 ? originalLines[originalLineIndex] : nil)
                originalLineIndex -= 1
                i -= 1
            }
        }

        var insertCountEmitted = 0
        for event in insertEvents.reversed() {
            lines.onInsert?(event.index + insertCountEmitted, event.amount)
            insertCountEmitted += event.amount
        }
        let amountToTrim = max(0, originalLinesLength + countToInsert - lines.maxLength)
        if amountToTrim > 0 {
            lines.onTrim?(amountToTrim)
        }
    }

    // MARK: 制表位

    /// 不带参数：全部重设。带参数：从这一列往左最近的制表位起，往右补齐
    func setupTabStops(_ start: Int? = nil) {
        var i = 0
        if let start {
            i = tabs[start] ? start : prevStop(start)
        } else {
            tabs = TabStops()
        }
        while i < cols {
            tabs[i] = true
            i += optionsService.rawOptions.tabStopWidth
        }
    }

    func prevStop(_ from: Int? = nil) -> Int {
        var x = (from ?? self.x) - 1
        while !tabs[x] && x > 0 {
            x -= 1
        }
        return x >= cols ? cols - 1 : max(x, 0)
    }

    func nextStop(_ from: Int? = nil) -> Int {
        var x = (from ?? self.x) + 1
        while !tabs[x] && x < cols {
            x += 1
        }
        return x >= cols ? cols - 1 : max(x, 0)
    }

    // MARK: 行标记

    func addMarker(_ y: Int) -> Marker {
        let marker = Marker(y)
        markers.append(marker)
        return marker
    }

    func clearMarkers(_ y: Int) {
        if markers.isEmpty { return }
        for marker in markers where marker.line == y {
            marker.dispose()
        }
        removeDisposedMarkers()
    }

    func clearAllMarkers() {
        let disposed = markers
        markers = []
        for marker in disposed {
            marker.dispose()
        }
    }

    private func handleTrim(_ amount: Int) {
        onTrim?(amount)
        if markers.isEmpty { return }
        for marker in markers {
            marker.line -= amount
            if marker.line < 0 {
                marker.dispose()
            }
        }
        removeDisposedMarkers()
    }

    private func handleInsert(_ index: Int, _ amount: Int) {
        for marker in markers where marker.line >= index {
            marker.line += amount
        }
    }

    private func handleDelete(_ index: Int, _ amount: Int) {
        if markers.isEmpty { return }
        for marker in markers {
            if marker.line >= index && marker.line < index + amount {
                marker.dispose()
            }
            if marker.line > index {
                marker.line -= amount
            }
        }
        removeDisposedMarkers()
    }

    private func removeDisposedMarkers() {
        markers.removeAll { $0.isDisposed }
    }
}

/// 制表位，下标是列号
struct TabStops {
    private var stops: [Bool] = []

    subscript(column: Int) -> Bool {
        get { column >= 0 && column < stops.count && stops[column] }
        set {
            guard column >= 0 else { return }
            while stops.count <= column {
                stops.append(false)
            }
            stops[column] = newValue
        }
    }
}
