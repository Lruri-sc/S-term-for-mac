/// 选区一次扩多少：拖选按字，双击之后拖按词，三击之后拖按段
enum Granularity { case character, word, paragraph }

/// 鼠标点中的一个插入位置
struct TextPoint<Position: Comparable> {
    var position: Position
    /// 折行的地方，同一个位置既是上一行的末尾又是下一行的开头：点在上一行末尾时为 true
    var isLineEnd = false
}

/// 能在里面选中文字的地方：终端的所有行，或者查找框
protocol SelectionSpace {
    associatedtype Position: Comparable
    /// 从这里起选，按 granularity 应该从哪开始
    func start(of granularity: Granularity, at point: TextPoint<Position>) -> Position
    /// 选到这里，按 granularity 应该到哪为止
    func end(of granularity: Granularity, at point: TextPoint<Position>) -> Position
    /// 紧挨着的前一个能停插入点的位置
    func position(before position: Position) -> Position
    /// 两个位置之间隔着多少个字，换行也算一个
    func distance(from start: Position, to end: Position) -> Int
}

/// 选区怎么跟着点击和拖动变，规则照 Blink 的 selection_adjuster.cc / selection_controller.cc
struct SelectionRange<Position: Comparable>: Equatable {
    /// 先落下的一端；拖动时它不动
    var base: Position
    var extent: Position
    /// 只有一个插入点、又停在折行的地方时：画在上一行末尾，而不是下一行开头
    var isLineEnd = false

    var start: Position { min(base, extent) }
    var end: Position { max(base, extent) }

    init(base: Position, extent: Position, isLineEnd: Bool = false) {
        self.base = base
        self.extent = extent
        self.isLineEnd = isLineEnd
    }

    init(caret position: Position) { self.init(base: position, extent: position) }
    init(caret point: TextPoint<Position>) { self.init(base: point.position, extent: point.position, isLineEnd: point.isLineEnd) }

    /// 从 base 选到 extent；两端重合的话就是鼠标指着的那个插入点
    private init(from base: Position, to extent: Position, pointing point: TextPoint<Position>) {
        self.init(base: base, extent: extent, isLineEnd: base == extent && point.isLineEnd)
    }

    /// 双击 / 三击：选中点着的那个词 / 那一段
    init<Space: SelectionSpace>(selecting granularity: Granularity, at point: TextPoint<Position>, in space: Space) where Space.Position == Position {
        self.init(from: space.start(of: granularity, at: point), to: space.end(of: granularity, at: point), pointing: point)
    }

    /// Shift+点击：离得近的那一端挪过来，另一端成为新的起点
    func extended<Space: SelectionSpace>(toInclude point: TextPoint<Position>, by granularity: Granularity, in space: Space) -> Self where Space.Position == Position {
        let target = point.position
        if start == end, target == start { return self }
        let movesStart = target < start
            || target <= end && space.distance(from: start, to: target) <= space.distance(from: target, to: end)
        return movesStart ? Self(from: end, to: space.start(of: granularity, at: point), pointing: point)
                          : Self(from: start, to: space.end(of: granularity, at: point), pointing: point)
    }

    /// 拖动：起点那一头不动。按词 / 段拖到起点的另一侧时，起点要换到它那个词的另一头，保证那个词始终整个选中
    func dragged<Space: SelectionSpace>(to point: TextPoint<Position>, by granularity: Granularity, in space: Space) -> Self where Space.Position == Position {
        let wasForward = base <= extent
        if point.position < base {
            return Self(from: wasForward ? space.end(of: granularity, at: TextPoint(position: base)) : base,
                        to: space.start(of: granularity, at: point), pointing: point)
        }
        let newBase = wasForward || granularity == .character ? base
            : space.start(of: granularity, at: TextPoint(position: space.position(before: base)))
        return Self(from: newBase, to: space.end(of: granularity, at: point), pointing: point)
    }
}
