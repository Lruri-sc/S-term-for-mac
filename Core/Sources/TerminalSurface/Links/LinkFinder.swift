import CoreGraphics
import InputLogic
import RowLayout
import TerminalEngine

/// 指针底下的链接。三种来源：程序自己标的超链接（OSC 8），输出里长得像网址的文字，和输出里提到的文件。
/// 长的会折成几个网格行，所以按逻辑行找。
struct LinkFinder {
    enum Target {
        case url(String)
        case file(FileReference)
    }

    struct Link {
        let target: Target
        /// 要加下划线的几段
        let spans: [RowSpan]
    }

    let terminal: Terminal
    let container: ScrollContainer
    /// 这几个文件里第一个真的有的
    let existingFile: ([FileReference]) -> Int?

    func link(atX x: Double, y: Double) -> Link? {
        container.layoutIfNeeded()
        guard let index = container.pointing.row(atX: x, y: y) else { return nil }
        let rows = container.rows, box = rows.rows[index].box, origin = container.origin(ofRow: index)
        guard let offset = box.textIndex(atX: x - origin.x, y: y - origin.y) else { return nil }

        if let link = markedLink(row: index, textOffset: offset, box) { return link }
        let line = LogicalLine(containing: index, in: rows)
        guard let position = line.index(row: index, offset: offset) else { return nil }
        if let range = URLDetector.url(at: position, in: line.text) {
            return Link(target: .url(String(decoding: line.text[range], as: UTF16.self)), spans: line.spans(of: range))
        }
        let candidates = PathDetector.candidates(at: position, in: line.text)
        guard !candidates.isEmpty, let found = existingFile(candidates.map(\.file)) else { return nil }
        return Link(target: .file(candidates[found].file), spans: line.spans(of: candidates[found].range))
    }

    /// OSC 8
    private func markedLink(row index: Int, textOffset offset: Int, _ box: RowBox) -> Link? {
        guard let line = terminal.buffer.active.getLine(index), let column = line.column(ofTextIndex: offset, cols: terminal.cols) else { return nil }
        let id = { (x: Int) in x < line.length ? line.attributes(x).urlId : 0 }
        guard id(column) != 0, let url = terminal.linkURI(id: id(column)), !url.isEmpty else { return nil }
        let columns = Hyperlink.columns(around: column, columnCount: terminal.cols, linkID: id)
        let length = { (end: Int) in line.translateToString(trimRight: false, startCol: 0, endCol: end).count }
        let range = min(length(columns.lowerBound), box.text.count)..<min(length(columns.upperBound + 1), box.text.count)
        let target = FileURL.path(of: url).map { Target.file(FileReference(path: $0)) } ?? .url(url)
        return Link(target: target, spans: range.isEmpty ? [] : [RowSpan(row: index, range: range)])
    }
}
