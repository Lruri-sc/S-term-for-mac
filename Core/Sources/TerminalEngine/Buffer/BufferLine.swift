/// 一格占几个 UInt32
let CELL_SIZE = 3

/// 格内各字段的偏移
enum Cell {
    static let CONTENT = 0
    static let FG = 1
    static let BG = 2
}

/// 缩短后占着的内存超过需要的这么多倍，就换一块小的
private let CLEANUP_THRESHOLD = 2

/// 一行格子（BufferLine）。引擎内部的行对象直接对外，读取方法见 Public/BufferLine+Reading.swift。
///
/// 每格 3 个 UInt32：
///
///     | wcwidth(2) comb(1) codepoint(21) | flags(8) R(8) G(8) B(8) | flags(8) R(8) G(8) B(8) |
///     |            content               |            fg           |            bg           |
///
/// 下标越界时照 JS 类型化数组的规矩：读出来是 0，写进去没有效果。引擎里确实有靠这一点才成立的
/// 路径（备用屏的行可能比列数长、零宽字符能把光标推到行尾之外），所以边界检查不能换成断言。
public final class BufferLine {
    private var data: UnsafeMutablePointer<UInt32>
    /// data 能放多少格
    private var capacity: Int
    /// 组合字符：列号 → 整格文本（UTF-16）。
    /// 格子被普通字符盖掉时这里的旧条目不清，原版也不清，而且 copyCellsFrom 会连旧条目一起搬。
    private var combined: [Int: [UInt16]] = [:]
    /// 扩展属性，按列号对应；用到时才分配。只有 bg 带 HAS_EXTENDED 的格子，对应的内容才有意义。
    private var extendedAttrs: UnsafeMutablePointer<ExtendedAttrs>?

    // 公开的存储属性每次读写都要做动态独占检查，热路径上占到三成时间，所以存储一律不公开

    /// 格子数
    public var length: Int { cellCount }
    private var cellCount: Int

    /// 这一行是不是上一行软折行下来的
    public var isWrapped: Bool {
        get { isSoftWrapped }
        set { isSoftWrapped = newValue }
    }
    private var isSoftWrapped: Bool

    init(_ cols: Int, _ fillCellData: CellData = CellData(), _ isWrapped: Bool = false) {
        capacity = cols
        data = .allocate(capacity: cols * CELL_SIZE)
        cellCount = cols
        isSoftWrapped = isWrapped
        setCells(from: 0, to: cols, fillCellData)
    }

    /// 完整拷贝一行
    private init(copying line: BufferLine) {
        capacity = line.length
        data = .allocate(capacity: capacity * CELL_SIZE)
        cellCount = 0
        isSoftWrapped = false
        copyFrom(line)
    }

    deinit {
        data.deallocate()
        extendedAttrs?.deallocate()
    }

    // MARK: 读一格的某个字段

    @inline(__always)
    private func contains(_ index: Int) -> Bool {
        UInt(bitPattern: index) < UInt(bitPattern: length)
    }

    @inline(__always)
    func getContent(_ index: Int) -> UInt32 {
        contains(index) ? data[index * CELL_SIZE + Cell.CONTENT] : 0
    }

    @inline(__always)
    func getFg(_ index: Int) -> UInt32 {
        contains(index) ? data[index * CELL_SIZE + Cell.FG] : 0
    }

    @inline(__always)
    func getBg(_ index: Int) -> UInt32 {
        contains(index) ? data[index * CELL_SIZE + Cell.BG] : 0
    }

    @inline(__always)
    func getWidth(_ index: Int) -> UInt32 {
        getContent(index) >> Content.WIDTH_SHIFT
    }

    @inline(__always)
    func hasWidth(_ index: Int) -> Bool {
        getContent(index) & Content.WIDTH_MASK != 0
    }

    /// 有没有字符。空格子没有，但它的 fg / bg 可能不是默认值
    @inline(__always)
    func hasContent(_ index: Int) -> Bool {
        getContent(index) & Content.HAS_CONTENT_MASK != 0
    }

    @inline(__always)
    func isProtected(_ index: Int) -> Bool {
        getBg(index) & BgFlags.PROTECTED != 0
    }

    /// 扩展属性；没有的格子给默认值
    func getExtendedAttrs(_ index: Int) -> ExtendedAttrs {
        guard getBg(index) & BgFlags.HAS_EXTENDED != 0, let extendedAttrs else { return ExtendedAttrs() }
        return extendedAttrs[index]
    }

    /// 组合字符格子的整格文本
    func getCombined(_ index: Int) -> [UInt16] {
        combined[index] ?? []
    }

    // MARK: 写格子

    @inline(__always)
    func setCell(_ index: Int, _ cell: CellData) {
        guard contains(index) else { return }
        write(index, cell.content, cell.fg, cell.bg)
        if cell.bg & BgFlags.HAS_EXTENDED != 0 {
            extendedAttrsStorage()[index] = cell.extended
        }
    }

    /// 同一格内容写满 [start, end)。调用方保证范围在行内
    private func setCells(from start: Int, to end: Int, _ cell: CellData) {
        guard start < end else { return }
        for index in start..<end {
            write(index, cell.content, cell.fg, cell.bg)
        }
        if cell.bg & BgFlags.HAS_EXTENDED != 0 {
            (extendedAttrsStorage() + start).update(repeating: cell.extended, count: end - start)
        }
    }

    /// 输入处理用的写法：码点 + 宽度 + 当前样式
    @inline(__always)
    func setCellFromCodepoint(_ index: Int, _ codePoint: UInt32, _ width: UInt32, _ attrs: AttributeData) {
        guard contains(index) else { return }
        write(index, codePoint | width << Content.WIDTH_SHIFT, attrs.fg, attrs.bg)
        if attrs.bg & BgFlags.HAS_EXTENDED != 0 {
            extendedAttrsStorage()[index] = attrs.extended
        }
    }

    private func setCellFromCodepoint(_ index: Int, _ codePoint: UInt32, _ width: UInt32, _ fillCellData: CellData) {
        setCell(index, CellData(content: codePoint | width << Content.WIDTH_SHIFT,
                                fg: fillCellData.fg, bg: fillCellData.bg, extended: fillCellData.extended))
    }

    /// 连续写 count 个单宽字符，效果等于逐个 setCellFromCodepoint。print 处理 ASCII 段的快路径。
    /// 调用方保证 index 不为负；超出行尾的部分丢弃
    func setNarrowCells(_ index: Int, _ codePoints: UnsafePointer<UInt32>, _ count: Int, _ attrs: AttributeData) {
        let count = min(count, length - index)
        guard count > 0 else { return }
        let fg = attrs.fg
        let bg = attrs.bg
        var cell = data + index * CELL_SIZE
        for i in 0..<count {
            cell[Cell.CONTENT] = codePoints[i] | 1 << Content.WIDTH_SHIFT
            cell[Cell.FG] = fg
            cell[Cell.BG] = bg
            cell += CELL_SIZE
        }
        if bg & BgFlags.HAS_EXTENDED != 0 {
            (extendedAttrsStorage() + index).update(repeating: attrs.extended, count: count)
        }
    }

    /// 把一个零宽字符叠到已有的格子上
    func addCodepointToCell(_ index: Int, _ codePoint: UInt32, _ width: UInt32) {
        guard contains(index) else { return }
        var content = getContent(index)
        if content & Content.IS_COMBINED_MASK != 0 {
            // 叠多少个由程序说了算，再多就不收了：每次重画这一行都要把它们全排一遍。最长的表情 15 个，乱码艺术字也就四十来个
            guard combined[index, default: []].count < 64 else { return }
            combined[index, default: []].append(codePoint: codePoint)
        } else if content & Content.CODEPOINT_MASK != 0 {
            var text: [UInt16] = []
            text.append(codePoint: content & Content.CODEPOINT_MASK)
            text.append(codePoint: codePoint)
            combined[index] = text
            content &= ~Content.CODEPOINT_MASK
            content |= Content.IS_COMBINED_MASK
        } else {
            content = codePoint | 1 << Content.WIDTH_SHIFT
        }
        if width != 0 {
            content &= ~Content.WIDTH_MASK
            content |= width << Content.WIDTH_SHIFT
        }
        data[index * CELL_SIZE + Cell.CONTENT] = content
    }

    @inline(__always)
    private func write(_ index: Int, _ content: UInt32, _ fg: UInt32, _ bg: UInt32) {
        let cell = data + index * CELL_SIZE
        cell[Cell.CONTENT] = content
        cell[Cell.FG] = fg
        cell[Cell.BG] = bg
    }

    /// 这一行的格子指着哪些链接
    func collectLinkIds(into ids: inout Set<Int>) {
        guard let extendedAttrs else { return }
        var last = 0
        for x in 0..<length where getBg(x) & BgFlags.HAS_EXTENDED != 0 {
            let id = extendedAttrs[x].urlId
            if id != last { ids.insert(id) }
            last = id
        }
    }

    private func extendedAttrsStorage() -> UnsafeMutablePointer<ExtendedAttrs> {
        if let extendedAttrs { return extendedAttrs }
        let storage = UnsafeMutablePointer<ExtendedAttrs>.allocate(capacity: capacity)
        storage.initialize(repeating: ExtendedAttrs(), count: capacity)
        extendedAttrs = storage
        return storage
    }

    // MARK: 插入 / 删除 / 替换

    func insertCells(_ position: Int, _ n: Int, _ fillCellData: CellData) {
        guard length > 0 else { return }
        let pos = position % length

        // 从宽字符的后半格插入：前半格也不成立了
        if pos != 0 && getWidth(pos - 1) == 2 {
            setCellFromCodepoint(pos - 1, 0, 1, fillCellData)
        }

        if n < length - pos {
            moveCells(from: pos, to: pos + n, count: length - pos - n)
            setCells(from: pos, to: pos + n, fillCellData)
        } else {
            setCells(from: pos, to: length, fillCellData)
        }

        // 行尾只剩前半格的宽字符
        if getWidth(length - 1) == 2 {
            setCellFromCodepoint(length - 1, 0, 1, fillCellData)
        }
    }

    func deleteCells(_ position: Int, _ n: Int, _ fillCellData: CellData) {
        guard length > 0 else { return }
        let pos = position % length
        if n < length - pos {
            moveCells(from: pos + n, to: pos, count: length - pos - n)
            setCells(from: length - n, to: length, fillCellData)
        } else {
            setCells(from: pos, to: length, fillCellData)
        }

        // 接缝两侧被切开的宽字符
        if pos != 0 && getWidth(pos - 1) == 2 {
            setCellFromCodepoint(pos - 1, 0, 1, fillCellData)
        }
        if getWidth(pos) == 0 && !hasContent(pos) {
            setCellFromCodepoint(pos, 0, 1, fillCellData)
        }
    }

    func replaceCells(_ start: Int, _ end: Int, _ fillCellData: CellData, _ respectProtect: Bool = false) {
        if respectProtect {
            if start != 0 && getWidth(start - 1) == 2 && !isProtected(start - 1) {
                setCellFromCodepoint(start - 1, 0, 1, fillCellData)
            }
            if end < length && getWidth(end - 1) == 2 && !isProtected(end) {
                setCellFromCodepoint(end, 0, 1, fillCellData)
            }
            var index = start
            while index < end && index < length {
                if !isProtected(index) {
                    setCell(index, fillCellData)
                }
                index += 1
            }
            return
        }

        // 两端被切开的宽字符：左边剩前半格、右边剩后半格，都清成空格子
        if start != 0 && getWidth(start - 1) == 2 {
            setCellFromCodepoint(start - 1, 0, 1, fillCellData)
        }
        if end < length && getWidth(end - 1) == 2 {
            setCellFromCodepoint(end, 0, 1, fillCellData)
        }
        setCells(from: start, to: min(end, length), fillCellData)
    }

    /// 行内搬动一段格子，效果等于原版逐格 `setCell(to + i, loadCell(from + i))`
    private func moveCells(from: Int, to: Int, count: Int) {
        guard count > 0, from != to else { return }
        if !combined.isEmpty {
            for step in 0..<count {
                // 往右搬从右端开始，免得读到刚覆盖掉的条目
                let i = to > from ? count - 1 - step : step
                if getContent(from + i) & Content.IS_COMBINED_MASK != 0 {
                    combined[to + i] = combined[from + i]
                }
            }
        }
        // update(from:) 允许两段重叠
        (data + to * CELL_SIZE).update(from: data + from * CELL_SIZE, count: count * CELL_SIZE)
        if let extendedAttrs {
            (extendedAttrs + to).update(from: extendedAttrs + from, count: count)
        }
    }

    // MARK: 整行操作

    /// 改成 cols 格，多出来的用 fillCellData 填
    func resize(_ cols: Int, _ fillCellData: CellData) {
        if cols == length { return }
        if cols > length {
            let oldLength = length
            reserve(cols)
            cellCount = cols
            setCells(from: oldLength, to: cols, fillCellData)
            return
        }
        if !combined.isEmpty {
            combined = combined.filter { $0.key < cols }
        }
        cellCount = cols
        // 原版攒到空闲时再回收，这里直接换，内容一样
        if cols * CLEANUP_THRESHOLD < capacity {
            reallocate(cols)
        }
    }

    func fill(_ fillCellData: CellData, _ respectProtect: Bool = false) {
        if respectProtect {
            for index in 0..<length where !isProtected(index) {
                setCell(index, fillCellData)
            }
            return
        }
        if !combined.isEmpty {
            combined = [:]
        }
        setCells(from: 0, to: length, fillCellData)
    }

    /// 变成 line 的完整拷贝
    func copyFrom(_ line: BufferLine) {
        reserve(line.length, keepingContents: false)
        cellCount = line.length
        data.update(from: line.data, count: length * CELL_SIZE)
        if let source = line.extendedAttrs {
            extendedAttrsStorage().update(from: source, count: length)
        }
        if !combined.isEmpty || !line.combined.isEmpty {
            combined = line.combined
        }
        isWrapped = line.isWrapped
    }

    func clone() -> BufferLine {
        BufferLine(copying: self)
    }

    /// 去掉右侧空格子后的长度（写进去的空格算内容）
    func getTrimmedLength() -> Int {
        var index = length - 1
        while index >= 0 {
            let content = data[index * CELL_SIZE + Cell.CONTENT]
            if content & Content.HAS_CONTENT_MASK != 0 {
                return index + Int(content >> Content.WIDTH_SHIFT)
            }
            index -= 1
        }
        return 0
    }

    /// 从另一行（也可能就是自己）拷一段格子，回流用
    func copyCellsFrom(_ src: BufferLine, _ srcCol: Int, _ destCol: Int, _ length: Int, _ applyInReverse: Bool) {
        var cell = applyInReverse ? length - 1 : 0
        let step = applyInReverse ? -1 : 1
        while cell >= 0 && cell < length {
            setCell(destCol + cell, CellData(content: src.getContent(srcCol + cell),
                                             fg: src.getFg(srcCol + cell),
                                             bg: src.getBg(srcCol + cell),
                                             extended: src.getExtendedAttrs(srcCol + cell)))
            cell += step
        }

        // srcCol 右边的组合文本全部跟着搬，不管在不在拷贝范围内。
        // src 就是自己、又是往右搬时，后面的条目会读到刚写进去的值（原版的毛病），所以这里必须现读现写
        if src.combined.isEmpty { return }
        for key in src.combined.keys.sorted() where key >= srcCol {
            combined[key - srcCol + destCol] = src.combined[key]
        }
    }

    // MARK: 内存

    private func reserve(_ cols: Int, keepingContents: Bool = true) {
        if cols > capacity {
            reallocate(cols, keepingContents: keepingContents)
        }
    }

    private func reallocate(_ cols: Int, keepingContents: Bool = true) {
        let kept = keepingContents ? min(length, cols) : 0
        let newData = UnsafeMutablePointer<UInt32>.allocate(capacity: cols * CELL_SIZE)
        newData.update(from: data, count: kept * CELL_SIZE)
        data.deallocate()
        data = newData
        capacity = cols
        if let oldExtendedAttrs = extendedAttrs {
            extendedAttrs = nil
            extendedAttrsStorage().update(from: oldExtendedAttrs, count: kept)
            oldExtendedAttrs.deallocate()
        }
    }
}
