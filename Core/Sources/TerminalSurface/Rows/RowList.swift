import InputLogic
import RowLayout
import TerminalEngine

/// 画面上的所有行，和引擎当前缓冲区的行一一对应。
///
/// 只有还可能变化的行才重画：屏幕上的，和上次画完之后新滚进回滚区的。回滚区满了会从头上丢行，
/// 丢了几行由引擎报，删掉同样数量的行就行，剩下的不用动 —— 靠比对内容去猜，遇到重复的行（空行最常见）
/// 就会猜错，从此画面和缓冲区错开。
final class RowList {
    private let typesetter: RowTypesetter
    private(set) var rows: [Row] = []
    private(set) var isAlternate = false
    private var nextID = 0
    /// 这个下标之前的行已经冻结并且画过
    private var paintedUpTo = 0
    /// 上次渲染之后引擎从普通缓冲区头上丢了多少行
    private var pendingTrim = 0
    /// 重画过、宽度还没适配的备用屏行
    private var fitQueue: [Row] = []
    private var stack = RowStack()

    /// 容器宽度，CSS px
    private(set) var width = 0.0
    /// 还欠着几行内容没取
    private(set) var staleCount = 0
    /// 从这个下标起都不欠了。补的时候从这里往前找，不然每一帧都要先把补完的那些数一遍
    private var staleEnd = 0

    /// 行文本或换行标记变了：查找命中要重算
    var onTextChanged: () -> Void = {}

    init(typesetter: RowTypesetter) { self.typesetter = typesetter }

    // MARK: 认行

    var firstID: Int { rows.first?.id ?? nextID }

    /// 已经不在了的行返回 nil
    func index(of id: Int) -> Int? {
        let index = id - firstID
        return rows.indices.contains(index) ? index : nil
    }

    // MARK: 引擎来的通知

    func noteTrim(_ count: Int) { pendingTrim += count }

    /// 历史上限改小了：裁掉的行当场丢掉，剩下的还认得。等到渲染时再看，行比画面上的少，会当成清过屏全部重建
    func dropTrimmedRows() {
        guard !isAlternate, pendingTrim > 0, pendingTrim < rows.count else { return }
        dropFront(pendingTrim)
        pendingTrim = 0
    }

    /// 下次渲染时把整个缓冲区重新对一遍。这期间报的丢行数不算数，反正全部重画。
    /// `keepingCache`：屏幕上内容没变的行仍然不用重画
    func invalidateAll(keepingCache: Bool = false) {
        pendingTrim = 0
        paintedUpTo = 0
        if !keepingCache { dropCaches() }
    }

    /// 屏幕上的行下次渲染时重画，冻结的行不动
    func dropCaches() { for row in rows { row.isCached = false } }

    /// 行距变了：每一行身上按旧行距算出来的东西全部作废
    func rowPitchChanged() {
        for row in rows {
            if row.box.content.isCollapsed { row.marginChanged = true }
            row.box.invalidateLayout()
        }
        dropCaches()
        paintedUpTo = 0
        stack.invalidate(from: 0)
    }

    // MARK: 渲染

    /// 让每一行的内容跟上引擎。`isDeferrable` 说哪些行可以先欠着
    func render(_ buffer: BufferView, cols: Int, isDeferrable: (Int) -> Bool) {
        if buffer.isAlternate != isAlternate {
            isAlternate = buffer.isAlternate
            rebuild()                                          // 切屏时连相同的文字也要按新模式重新排版
        }
        if buffer.length < rows.count {
            rebuild()                                          // 清屏 / 清回滚，整体重建
        } else if !isAlternate {
            // 备用屏没有回滚，它每滚一行也报丢行，但整屏本来就逐帧重画
            if pendingTrim >= rows.count { rebuild() } else if pendingTrim > 0 { dropFront(pendingTrim) }
        }
        pendingTrim = 0
        while rows.count < buffer.length { append() }

        let baseY = buffer.baseY
        for y in max(0, min(paintedUpTo, baseY))..<buffer.length {
            if isDeferrable(y) { postpone(y) } else { paint(y, buffer.getLine(y), isFrozen: y < baseY, cols: cols) }
        }
        paintedUpTo = baseY
        fitAlternateRows()
    }

    /// 这次渲染要从引擎取内容的行数
    func pendingCount(_ buffer: BufferView) -> Int {
        buffer.length - max(0, min(paintedUpTo - pendingTrim, buffer.baseY))
    }

    private func postpone(_ y: Int) {
        let row = rows[y]
        if !row.isStale {
            row.isStale = true
            staleCount += 1
            staleEnd = max(staleEnd, y + 1)
        }
        row.isCached = false
        onTextChanged()
    }

    /// 从新到旧把欠着的行补上，直到 `isOutOfTime` 说停，至少补一行。看画面的人往上翻时先碰到的是新的
    func catchUp(_ buffer: BufferView, cols: Int, isOutOfTime: () -> Bool = { false }) {
        while staleCount > 0, staleEnd > 0 {
            staleEnd -= 1
            guard rows[staleEnd].isStale else { continue }
            catchUp(staleEnd..<staleEnd + 1, buffer, cols: cols)
            if isOutOfTime() { return }
        }
    }

    /// 补上某几行。上次渲染之后引擎可能又丢了几行，下标要错开；已经丢掉的那些就空着，下次渲染会连行一起删掉
    func catchUp(_ range: Range<Int>, _ buffer: BufferView, cols: Int) {
        for y in range where rows[y].isStale { paint(y, buffer.getLine(y - pendingTrim), isFrozen: y - pendingTrim < buffer.baseY, cols: cols) }
    }

    private func paint(_ y: Int, _ line: BufferLine?, isFrozen: Bool, cols: Int) {
        let row = rows[y]
        if row.isStale {
            row.isStale = false
            staleCount -= 1
            stack.invalidate(from: y)
        }
        let content = typesetter.builder.content(of: line, cols: cols)
        // 行尾多几个空格时画出来的内容不变，但拼软折行要用，所以放在"内容没变"的提前返回之前更新
        let signature = line?.translateToString(trimRight: true) ?? []
        let isWrapped = line?.isWrapped ?? false
        if row.box.signature != signature || row.box.isWrapped != isWrapped {
            row.box.signature = signature
            row.box.isWrapped = isWrapped
            onTextChanged()
        }
        let wasCached = row.isCached
        row.isCached = !isFrozen
        if wasCached, row.box.content == content { return }

        if row.box.content.isCollapsed != content.isCollapsed { row.marginChanged = true }
        // 备用屏的行可能收过字距：内容一样也要从头适配一遍
        if isAlternate { row.box.invalidateLayout() }
        if row.box.setContent(content) { stack.invalidate(from: y) }
        row.contentReplaced()
        onTextChanged()
        if isAlternate, !content.isAnchored { fitQueue.append(row) }
    }

    /// 备用屏的行不折行，比容器宽的话右边那截直接被裁掉、看不见：重画过的行收紧字距或缩字号塞进去
    private func fitAlternateRows() {
        for row in fitQueue { row.box.fitToWidth() }
        fitQueue.removeAll(keepingCapacity: true)
    }

    private func append() {
        let row = Row(id: nextID, box: RowBox(typesetter: typesetter))
        nextID += 1
        row.box.setGeometry(width: width, alternate: isAlternate)
        rows.append(row)
        stack.invalidate(from: rows.count - 1)
    }

    private func dropFront(_ count: Int) {
        if staleCount > 0 { staleCount -= rows.prefix(count).reduce(0) { $0 + ($1.isStale ? 1 : 0) } }
        rows.removeFirst(count)
        staleEnd = max(0, staleEnd - count)
        paintedUpTo = max(0, paintedUpTo - count)
        stack.removeFirst(count)
        onTextChanged()
    }

    private func rebuild() {
        rows.removeAll(keepingCapacity: true)
        fitQueue.removeAll()
        paintedUpTo = 0
        (staleCount, staleEnd) = (0, 0)
        stack.removeAll()
        onTextChanged()
    }

    // MARK: 排版

    /// 所有行排完的总高，设备像素
    var contentHeight: Double { stack.height }
    var needsLayout: Bool { !stack.isValid }

    /// 换了字体或缩放比，每一行多宽（设备像素）、多高都要重新算
    func invalidateGeometry() {
        for row in rows { row.box.setGeometry(width: width, alternate: isAlternate) }
        stack.invalidate(from: 0)
    }

    func setWidth(_ width: Double) {
        guard width != self.width else { return }
        self.width = width
        invalidateGeometry()
    }

    func layout() {
        stack.layout(rows, scale: typesetter.devicePixelRatio, usual: (RowTypesetter.rowMargin, typesetter.metrics.lineBoxHeight))
    }

    /// 上次排版时这一行 border box 的上下沿，设备像素，相对滚动内容的顶端。没排过版的行不能问
    func top(of index: Int) -> Double { stack.top(of: rows[index]) }
    func bottom(of index: Int) -> Double { stack.bottom(of: rows[index]) }

    /// 连同伸到行外面的字、光标，底边在哪
    func overflowBottom(of row: Row) -> Double {
        stack.bottom(of: row) + (row.isStale ? 0 : row.box.overflowBelow * typesetter.devicePixelRatio)
    }

    /// 已经排过版的行数，后面的是刚补进来的
    var placedCount: Int { stack.placedCount }

    /// 第一个底边低于 y 的行（设备像素，相对滚动内容顶端）；没有就是 `placedCount`
    func firstRow(endingAfter y: Double) -> Int { stack.firstRow(in: rows, endingAfter: y) }
}

extension RowList: LogicalLineSource {
    var rowCount: Int { rows.count }
    func isWrapped(row: Int) -> Bool { rows[row].box.isWrapped }
    func text(ofRow row: Int) -> [UInt16] { rows[row].box.text }
    func signature(ofRow row: Int) -> [UInt16] { rows[row].box.signature }
    func identity(ofRow row: Int) -> Int { rows[row].id }
}
