/// 查找（Cmd+F）的状态：命中了哪些、停在哪一处、计数怎么显示。高亮和滚动由调用方做：
/// search、step 之后把当前这一处滚到看得见的地方；refresh 之后不滚，用户可能正翻着别处。
public struct FindSession {
    public struct Match: Equatable {
        /// 命中开头所在那一行的身份（见 LogicalLineSource.identity）
        public let rowIdentity: Int
        /// 在逻辑行文本里的起点
        public let start: Int
        /// 要高亮的几段；软折行会把一处命中拆成几段，至少有一段
        public let spans: [RowSpan]
    }

    /// 命中太多（搜一个字母）时只留这么多，免得卡
    public static let maxMatches = 2000

    /// 从旧到新
    public private(set) var matches: [Match] = []
    /// 当前这一处在 matches 里的下标；没有命中时是 nil
    public private(set) var activeIndex: Int?
    /// 命中数超过上限，只留下了最新的那些
    public private(set) var isTruncated = false
    private var hasQuery = false

    public init() {}

    public var activeMatch: Match? { activeIndex.map { matches[$0] } }

    /// 查找框里的字变了：重新搜，停在最新的一处
    public mutating func search(_ query: [UInt16], in source: some LogicalLineSource) {
        collect(query, in: source)
        activeIndex = matches.indices.last
    }

    /// 画面变了：重搜一遍，尽量停在原来那一处
    public mutating func refresh(_ query: [UInt16], in source: some LogicalLineSource) {
        let current = activeMatch
        collect(query, in: source)
        activeIndex = matches.firstIndex { $0.rowIdentity == current?.rowIdentity && $0.start == current?.start } ?? matches.indices.last
    }

    public enum Direction: Int {
        /// "下一个"往更早的方向找：终端里要找的东西通常在上面
        case older = 1
        case newer = -1
    }

    /// 走到相邻的一处，到头绕回去。没有命中时返回 false。
    @discardableResult
    public mutating func step(_ direction: Direction) -> Bool {
        guard let activeIndex else { return false }
        self.activeIndex = (activeIndex - direction.rawValue + matches.count) % matches.count
        return true
    }

    /// 关掉查找条
    public mutating func close() { self = FindSession() }

    /// 查找条上的计数，序号从最新的一处数起："3/12"；命中数到了上限是 "3/2000+"
    public var counterText: String {
        guard let activeIndex else { return hasQuery ? "0" : "" }
        return "\(matches.count - activeIndex)/\(matches.count)\(isTruncated ? "+" : "")"
    }

    private mutating func collect(_ query: [UInt16], in source: some LogicalLineSource) {
        matches = []
        isTruncated = false
        hasQuery = !query.isEmpty
        guard let pattern = FindPattern(query) else { return }
        // 从最新的往回找，超量时留下的是新的
        var row = source.rowCount - 1
        while row >= 0, !isTruncated {
            let line = LogicalLine(containing: row, in: source)
            for start in pattern.matches(in: line.text).reversed() {
                let spans = line.spans(of: start..<start + pattern.length)
                guard let first = spans.first else { continue }      // 整处都落在没画出来的行尾空格上
                matches.append(Match(rowIdentity: source.identity(ofRow: first.row), start: start, spans: spans))
                if matches.count >= Self.maxMatches {
                    isTruncated = true
                    break
                }
            }
            row = line.parts[0].row - 1
        }
        matches.reverse()
    }
}
