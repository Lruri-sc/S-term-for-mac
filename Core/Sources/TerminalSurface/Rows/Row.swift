import RowLayout

/// 画面上的一行，相当于原版的一个 .history-line div。
final class Row {
    /// 从旧到新连续递增，回滚区从头上丢行、整屏重建都不会重复使用：选区端点、查找命中靠它认行
    let id: Int
    let box: RowBox
    /// 内容重画一次加一。落在旧内容里的东西（选区端点、链接下划线、滚动锚点）比对它就知道自己过没过期
    private(set) var version = 0
    /// 屏幕上的行记着自己画的是什么，内容没变就不用重画。滚进回滚区之后不再变，也就不记了
    var isCached = false
    /// 内容还没从引擎取：一帧里新来的行太多时，画面外的先欠着
    var isStale = false
    /// 上次排版之后折没折外边距变过
    var marginChanged = false

    /// 上次排版的结果，设备像素；`top` 是行列表自己的坐标，要用 `RowList.top(of:)` 换算
    fileprivate(set) var top = 0.0
    fileprivate(set) var height = 0.0
    fileprivate(set) var margin = 0.0

    init(id: Int, box: RowBox) {
        self.id = id
        self.box = box
    }

    func contentReplaced() { version += 1 }
}

/// 每一行在滚动内容里的位置。
///
/// 回滚区满了之后每来一行就从头上丢一行，历史又可能调到几万行，所以丢行时不去改剩下每一行的坐标：
/// 坐标只管往下长，另外记着第一行从哪里开始。
struct RowStack {
    /// 第一行（连外边距）的起点
    private var origin = 0.0
    /// 前面这么多行的位置是对的
    private var validCount = 0
    /// 排过版的行数。后面的是刚补进来的，还没有位置
    private(set) var placedCount = 0
    private(set) var height = 0.0

    var isValid = true

    func top(of row: Row) -> Double { row.top - origin }
    func bottom(of row: Row) -> Double { row.top + row.height - origin }

    mutating func invalidate(from index: Int) {
        validCount = min(validCount, index)
        isValid = false
    }

    mutating func removeFirst(_ count: Int) {
        validCount = max(0, validCount - count)
        placedCount = max(0, placedCount - count)
        isValid = false
    }

    mutating func removeAll() { self = RowStack(); isValid = false }

    /// 从第一个变过的行开始往下排。欠着的行按最常见的高度估：它们要么在贴着底看时的上方，要么在翻上去看时的下方，都不影响可见部分
    mutating func layout(_ rows: [Row], scale: Double, usual: (margin: Double, height: Double)) {
        var y = origin
        if validCount > 0 {
            let last = rows[validCount - 1]
            y = last.top + last.height + last.margin
            origin = rows[0].top - rows[0].margin
        }
        for row in rows[validCount...] {
            row.margin = (row.isStale ? usual.margin : row.box.margin) * scale
            row.height = (row.isStale ? usual.height : row.box.height) * scale
            row.marginChanged = false
            row.top = y + row.margin
            y = row.top + row.height + row.margin
        }
        (validCount, placedCount) = (rows.count, rows.count)
        height = rows.isEmpty ? 0 : y - origin
        isValid = true
    }

    /// 第一个底边低于 y 的行；没有就是 `placedCount`
    func firstRow(in rows: [Row], endingAfter y: Double) -> Int {
        var (low, high) = (0, placedCount)
        while low < high {
            let middle = (low + high) / 2
            if bottom(of: rows[middle]) > y { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
