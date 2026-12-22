import InputLogic
import RowLayout

/// 终端所有行的文字，后面接着查找条的计数。选区在它上面算边界、取文字。
///
/// `Place.row` 从 0 数到行数减一是各行；等于行数是"所有行之后"；再往后是查找框之前、查找条的计数。
struct DocumentText {
    let rows: RowList
    /// 查找条关着时是空的
    let counter: [UInt16]
    /// 画着光标的那一行
    let cursorRowID: Int?

    private var endRow: Int { rows.rows.count }
    private var findBarRow: Int { endRow + 1 }
    private var counterRow: Int { endRow + 2 }

    // MARK: 端点和位置互换

    /// 端点此刻在哪。它所在的行没了就退到最前面，行的内容换过了就退到行首
    func place(of position: DocumentPosition) -> Place {
        switch position {
        case .start: return firstPlace
        case .row(let id, let version, let position):
            guard let index = rows.index(of: id) else { return firstPlace }
            return Place(row: index, rows.rows[index].version == version ? position : .start)
        case .end: return Place(row: endRow, .start)
        case .findBar: return findBarPlace
        case .counter(let offset): return counterPlace(offset: offset)
        }
    }

    func position(of place: Place) -> DocumentPosition {
        if rows.rows.indices.contains(place.row) {
            let row = rows.rows[place.row]
            return .row(id: row.id, version: row.version, place.position)
        }
        if place.row == counterRow { return .counter(place.position.offset) }
        return place.row == findBarRow ? .findBar : .end
    }

    private var firstPlace: Place { Place(row: 0, .start) }
    /// 查找条的输入框在所有行之后、计数之前
    var findBarPlace: Place { Place(row: findBarRow, .start) }
    func counterPlace(offset: Int) -> Place { Place(row: counterRow, RowPosition(node: 0, offset: min(offset, counter.count))) }

    /// 同一个插入点的几种写法归成一种（行首、两个文本节点交界处）
    func canonical(_ place: Place) -> Place {
        guard rows.rows.indices.contains(place.row) else { return place }
        let text = self.text(ofRow: place.row)
        let paragraph = text.paragraph(of: place.position)
        return Place(row: place.row, text.position(paragraph: paragraph, offset: text.offset(of: place.position)))
    }

    func text(ofRow index: Int) -> RowText { RowText(rows.rows[index].box.content) }

    /// 三击计数、在计数里选词用
    private func paragraph(at place: Place) -> (text: [UInt16], offset: Int, index: Int)? {
        if rows.rows.indices.contains(place.row) {
            let text = self.text(ofRow: place.row)
            let index = text.paragraph(of: place.position)
            return (text.text(ofParagraph: index), text.offset(of: place.position), index)
        }
        return place.row == counterRow ? (counter, place.position.offset, 0) : nil
    }

    private func place(row: Int, paragraph: Int, offset: Int) -> Place {
        row == counterRow ? Place(row: row, RowPosition(node: 0, offset: offset))
                          : Place(row: row, text(ofRow: row).position(paragraph: paragraph, offset: offset))
    }

    /// 下一段的段首；计数后面什么都没有了
    private func paragraphStart(after place: Place, paragraph: Int) -> Place? {
        guard rows.rows.indices.contains(place.row) else { return nil }
        let text = self.text(ofRow: place.row)
        if paragraph + 1 < text.paragraphCount { return Place(row: place.row, text.lead(ofParagraph: paragraph + 1)) }
        return rows.rows[place.row].id == cursorRowID ? Place(row: place.row, text.cursor) : Place(row: place.row + 1, .start)
    }

    func end(ofRow index: Int) -> Place { Place(row: index, text(ofRow: index).end) }
}

extension DocumentText: SelectionSpace {
    func start(of granularity: Granularity, at point: TextPoint<Place>) -> Place {
        guard granularity != .character, let (text, offset, paragraph) = paragraph(at: point.position) else { return point.position }
        let start = granularity == .paragraph ? 0
            : WordBoundaries(text).wordStart(at: offset, side: side(at: point, offset: offset, length: text.count))
        return place(row: point.position.row, paragraph: paragraph, offset: start)
    }

    func end(of granularity: Granularity, at point: TextPoint<Place>) -> Place {
        guard granularity != .character, let (text, offset, paragraph) = paragraph(at: point.position) else { return point.position }
        // 三击整段连换行一起选；双击文字右边的空白选中的就是那个换行
        if granularity == .paragraph || offset == text.count {
            return paragraphStart(after: point.position, paragraph: paragraph)
                ?? place(row: point.position.row, paragraph: paragraph, offset: text.count)
        }
        let end = WordBoundaries(text).wordEnd(at: offset, side: side(at: point, offset: offset, length: text.count))
        return place(row: point.position.row, paragraph: paragraph, offset: end)
    }

    private func side(at point: TextPoint<Place>, offset: Int, length: Int) -> WordBoundaries.Side {
        let isAtVeryEnd = point.position.row == counterRow && offset == length
        return isAtVeryEnd || point.isLineEnd && offset > 0 && offset < length ? .previous : .next
    }

    func position(before position: Place) -> Place {
        if rows.rows.indices.contains(position.row), position.position == text(ofRow: position.row).cursor { return end(ofRow: position.row) }
        if let (_, offset, paragraph) = paragraph(at: position) {
            if offset > 0 { return place(row: position.row, paragraph: paragraph, offset: offset - 1) }
            if paragraph > 0 {
                let text = self.text(ofRow: position.row)
                return place(row: position.row, paragraph: paragraph - 1, offset: text.text(ofParagraph: paragraph - 1).count)
            }
        }
        let row = min(position.row, endRow) - 1
        return row >= 0 ? end(ofRow: row) : position
    }

    func distance(from start: Place, to end: Place) -> Int { plainText(from: start, to: end).count }
}

// MARK: 取文字

extension DocumentText {
    /// 等价于 selection.toString()：行与行之间一个换行，空行给出垫高度的那个 U+00A0（原样留着）。
    /// 复制走 `copyText`，这个只给拖出文字、判断"选中的东西是不是空的"用。
    func plainText(from start: Place, to end: Place) -> [UInt16] {
        var out: [UInt16] = []
        guard start < end else { return out }
        for row in start.row...min(end.row, counterRow) {
            if row > start.row, row != endRow { out.append(0x0A) }
            if row < endRow {
                out += selectedText(row: row, from: start, to: end)
            } else if row == counterRow {
                let from = start.row == row ? start.position.offset : 0
                out += counter[min(from, counter.count)..<(end.row == row ? min(end.position.offset, counter.count) : counter.count)]
            }
        }
        return out
    }

    /// 要复制的文字。空行就是空串，不带垫高度的 U+00A0（贴进 Python 是语法错误）；软折行的几行直接接上，
    /// 其余行之间才换行，不然一条长命令、长网址贴出来是断的
    func copyText(from start: Place, to end: Place) -> [UInt16] {
        guard start < end, start.row < endRow else { return plainText(from: start, to: end) }
        var out: [UInt16] = []
        for row in start.row...min(end.row, endRow - 1) {
            let box = rows.rows[row].box
            if row > start.row {
                if box.isWrapped { out += softWrapTail(ofRow: row - 1) } else { out.append(0x0A) }
            }
            if box.content.layout != .empty { out += selectedText(row: row, from: start, to: end) }
        }
        return out
    }

    private func softWrapTail(ofRow index: Int) -> ArraySlice<UInt16> {
        let box = rows.rows[index].box
        return LogicalLine.softWrapTail(signature: box.signature, textLength: box.text.count)
    }

    private func selectedText(row: Int, from start: Place, to end: Place) -> [UInt16] {
        let text = self.text(ofRow: row)
        var out: [UInt16] = []
        for (index, node) in text.nodes.enumerated() {
            let from = start.row == row ? offset(start.position, inNode: index, length: node.count) : 0
            let to = end.row == row ? offset(end.position, inNode: index, length: node.count) : node.count
            if from < to { out += node[from..<to] }
        }
        return out
    }

    /// 端点在这个节点里切在哪：在它前面的节点里就从头算，在后面的就到末尾
    private func offset(_ position: RowPosition, inNode index: Int, length: Int) -> Int {
        position.node == index ? max(0, min(position.offset, length)) : position.node < index ? 0 : length
    }
}
