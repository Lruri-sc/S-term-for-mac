import RowLayout

/// 滚动锚定：翻着回滚区看的时候，头上丢了行、上面的行变高变矮，正在看的那几行在画面上不动。
///
/// 浏览器自动做这件事，规则也照它的（Blink 的 ScrollAnchor）：锚点是视口里最靠上的一行；那一行只露出一部分时，
/// 是行里第一段看得见的文字。锚点选定后一直用到有人主动滚动为止；锚住的文字被重画掉了就重新选。
struct ScrollAnchor {
    private let rowID: Int
    /// 锚在行里的文字上时，那时的内容版本和是第几段文字；nil = 锚在行本身上
    private let text: (version: Int, node: Int)?
    /// 选定时锚点离视口顶端多远，设备像素
    private var distance = 0.0

    /// 按上一次排版的位置选
    init?(rows: RowList, scale: Double, offset: Int, viewHeight: Int) {
        let view = Double(offset)..<Double(offset + viewHeight)
        let index = rows.firstRow(endingAfter: view.lowerBound)
        guard index < rows.placedCount, rows.top(of: index) < view.upperBound else { return nil }
        let row = rows.rows[index]
        rowID = row.id
        let isFullyVisible = rows.top(of: index) >= view.lowerBound && rows.bottom(of: index) <= view.upperBound
        text = isFullyVisible ? nil : (row.version, Self.firstVisibleNode(of: row, top: rows.top(of: index), in: view, scale: scale))
        distance = position(in: rows, at: index, scale: scale) - view.lowerBound
    }

    /// 还在不在：行没被丢掉，锚住的文字也没被重画掉
    func isAlive(in rows: RowList) -> Bool {
        guard let index = rows.index(of: rowID) else { return false }
        return text.map { $0.version == rows.rows[index].version } ?? true
    }

    /// 锚点自己的外边距变了的话，位置变动是它自己造成的，浏览器不补偿，要在排版之前问
    func hasMarginChanged(in rows: RowList) -> Bool {
        rows.index(of: rowID).map { rows.rows[$0].marginChanged } ?? false
    }

    /// 排完版之后视口要跟着挪多少设备像素
    func displacement(in rows: RowList, scale: Double, offset: Int) -> Int {
        guard let index = rows.index(of: rowID) else { return 0 }
        func rounded(_ value: Double) -> Int { Int((value + 0.5).rounded(.down)) }
        return rounded(position(in: rows, at: index, scale: scale) - Double(offset)) - rounded(distance)
    }

    private func position(in rows: RowList, at index: Int, scale: Double) -> Double {
        let top = rows.top(of: index)
        guard let text else { return top }
        return top + (Self.verticalExtent(ofNode: text.node, in: rows.rows[index], scale: scale)?.lowerBound ?? 0)
    }

    /// 只有折成几行的流式行里，各段文字才不在同一个高度上
    private static func firstVisibleNode(of row: Row, top: Double, in view: Range<Double>, scale: Double) -> Int {
        guard case .flow(let nodes) = row.box.content.layout, row.box.height > row.box.pitch else { return 0 }
        return nodes.indices.first { node in
            verticalExtent(ofNode: node, in: row, scale: scale).map { top + $0.lowerBound < view.upperBound && top + $0.upperBound > view.lowerBound } ?? false
        } ?? 0
    }

    /// 某一段文字在行里从多高到多高
    private static func verticalExtent(ofNode node: Int, in row: Row, scale: Double) -> Range<Double>? {
        guard case .flow(let nodes) = row.box.content.layout, nodes.indices.contains(node) else { return nil }
        let start = nodes[..<node].reduce(0) { $0 + $1.text.count }
        return row.box.boundingRect(start..<start + nodes[node].text.count).map { $0.minY * scale..<$0.maxY * scale }
    }
}
