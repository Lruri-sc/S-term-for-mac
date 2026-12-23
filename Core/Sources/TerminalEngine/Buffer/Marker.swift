/// 行标记：某条 OSC 8 链接占着某一行
private struct Marker {
    /// 行号加上缓冲区已经从头上丢掉的行数，丢行时就不用逐个去改
    var position: Int
    let link: Int
    /// 这一行没了
    let onRemove: () -> Void
}

/// 一个缓冲区的全部行标记，按行号从小到大排。跟着缓冲区内容走，所在的行没了就删掉。
///
/// 原版每滚一行都把全部标记过一遍，链接一多，滚动就慢几百倍。
struct MarkerList {
    private var markers: [Marker] = []
    /// 最前面这么多个已经跟着行丢掉了，攒多了再一起删
    private var trimmedCount = 0
    private var trimmedLines = 0

    /// 行号不小于 line 的第一个
    private func index(of line: Int) -> Int {
        let position = line + trimmedLines
        var low = trimmedCount, high = markers.count
        while low < high {
            let middle = (low + high) / 2
            if markers[middle].position < position { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func indices(of lines: Range<Int>) -> Range<Int> {
        index(of: lines.lowerBound)..<index(of: lines.upperBound)
    }

    func contains(_ line: Int, link: Int) -> Bool {
        markers[indices(of: line..<line + 1)].last { $0.link == link } != nil
    }

    mutating func add(_ line: Int, link: Int, onRemove: @escaping () -> Void) {
        markers.insert(Marker(position: line + trimmedLines, link: link, onRemove: onRemove), at: index(of: line + 1))
    }

    mutating func remove(_ lines: Range<Int>) {
        let range = indices(of: lines)
        if range.isEmpty { return }
        let removed = Array(markers[range])
        markers.removeSubrange(range)
        removed.forEach { $0.onRemove() }
    }

    mutating func removeAll(where isUnused: (_ link: Int) -> Bool = { _ in true }) {
        let all = markers[trimmedCount...]
        markers = all.filter { !isUnused($0.link) }
        trimmedCount = 0
        all.forEach { if isUnused($0.link) { $0.onRemove() } }
    }

    /// 从头上丢了几行
    mutating func linesTrimmed(_ amount: Int) {
        trimmedLines += amount
        while trimmedCount < markers.count, markers[trimmedCount].position < trimmedLines {
            markers[trimmedCount].onRemove()
            trimmedCount += 1
        }
        if trimmedCount > 1000, trimmedCount > markers.count / 2 {
            markers.removeFirst(trimmedCount)
            trimmedCount = 0
        }
    }

    mutating func linesInserted(at line: Int, _ amount: Int) {
        move(from: line, by: amount)
    }

    mutating func linesDeleted(at line: Int, _ amount: Int) {
        remove(line..<line + amount)
        move(from: line + amount, by: -amount)
    }

    private mutating func move(from line: Int, by amount: Int) {
        for i in index(of: line)..<markers.count { markers[i].position += amount }
    }
}
