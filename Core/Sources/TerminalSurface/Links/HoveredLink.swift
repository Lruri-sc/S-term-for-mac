import InputLogic

/// 按住 Cmd 悬停着的链接：加下划线，指针换成手形
struct HoveredLink: Equatable {
    /// 标下划线的那几段，按行的身份记。行重画之后下划线就没了，要等鼠标再动一下才重新标上
    struct Mark: Equatable {
        let rowID: Int
        let version: Int
        let range: Range<Int>
    }

    let marks: [Mark]

    init(_ link: LinkFinder.Link, in rows: RowList) {
        marks = link.spans.map { Mark(rowID: rows.rows[$0.row].id, version: rows.rows[$0.row].version, range: $0.range) }
    }

    func ranges(on row: Row) -> [Range<Int>] {
        marks.filter { $0.rowID == row.id && $0.version == row.version }.map(\.range)
    }
}
