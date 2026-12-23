import Basics
import CoreGraphics
import Foundation
import Raster
import TerminalEngine

/// 行内的一个位置：第几个文本节点（空行垫的 U+00A0 也算一个节点）、节点里的 UTF-16 下标。
/// node = -1 表示停在行首（相当于 DOM 里的 (div, 0)）：行被重画后，落在里面的选区端点就变成这样。
public struct RowPosition: Hashable, Comparable {
    public var node: Int
    public var offset: Int
    public init(node: Int, offset: Int) { self.node = node; self.offset = offset }
    public static let start = RowPosition(node: -1, offset: 0)
    public static func < (a: RowPosition, b: RowPosition) -> Bool { a.node != b.node ? a.node < b.node : a.offset < b.offset }
}

/// 这一行要叠加画的东西
public struct RowOverlay {
    /// 选区在这一行里的部分。start = nil：从更早的行延续过来；end = nil：一直延续到后面某一行的文字里，行尾会多垫一格。
    /// 选区停在后面那一行的行首（`RowPosition.start`，三击选整段就是这样）时行尾不多垫，这一行的 end 要传 `RowBox.endPosition`
    public struct Selection { public var start: RowPosition?; public var end: RowPosition?; public init(start: RowPosition?, end: RowPosition?) { self.start = start; self.end = end } }
    public var selection: Selection?
    /// 查找命中 / 当前命中 / 按住 Cmd 悬停的链接，都是行文本下标 [from, to)
    public var matches: [Range<Int>] = []
    public var activeMatches: [Range<Int>] = []
    public var links: [Range<Int>] = []
    public init() {}

    var isEmpty: Bool { selection == nil && matches.isEmpty && activeMatches.isEmpty && links.isEmpty }
}

/// 缓冲区的一行，相当于原版的一个 `.history-line` div。
/// 所有坐标都是 CSS px，相对这一行 border box 的左上角。
public final class RowBox {
    public let typesetter: RowTypesetter
    public private(set) var content = RowContent.blank
    /// translateToString(true) 的结果，软折行拼接时靠它补上行尾没画出来的空格
    public var signature: [UInt16] = []
    public var isWrapped = false

    private var width = LayoutUnit.zero
    private(set) var isAlternate = false
    /// 备用屏的行整行收过的字距 / 缩过的字号。只收了字距时字号不记，之后缩放还跟着变
    private var fit: (letterSpacing: Double, fontSize: Double?)?
    /// 按旧行距排的，等着重画：内容相同也要当成变了
    private var isStale = false
    private var arranged: (row: RowArrangement, generation: Int)?
    private var cachedText: RowText?
    var cursor: RowCursor?
    var preedit: RowPreedit?
    var knownInkOverflow: (top: Int, bottom: Int)?

    public init(typesetter: RowTypesetter) { self.typesetter = typesetter }

    // MARK: 内容与尺寸

    /// 换内容，返回内容变没变。变了会清掉备用屏的适配
    @discardableResult public func setContent(_ content: RowContent) -> Bool {
        guard isStale || content != self.content else { return false }
        self.content = content
        isStale = false
        cachedText = nil
        fit = nil
        discardArrangement()
        (cursor, preedit) = (nil, nil)
        return true
    }

    /// 行距变了：按旧行距算的排版全部作废
    public func invalidateLayout() {
        isStale = true
        fit = nil
        discardArrangement()
    }

    /// 容器宽度；备用屏的行不折行、超出部分裁掉
    public func setGeometry(width: Double, alternate: Bool) {
        let width = typesetter.length(width)
        if alternate != isAlternate {
            isAlternate = alternate
            discardArrangement()
        }
        guard width != self.width else { return }
        self.width = width
        arranged?.row.flow?.reflow(width: width)
        knownInkOverflow = nil
    }

    private func discardArrangement() {
        arranged = nil
        knownInkOverflow = nil
    }

    /// 排好的样子，用到时才排
    var arrangement: RowArrangement {
        if let arranged, arranged.generation == typesetter.generation { return arranged.row }
        var fonts = RowFonts(typesetter)
        if let fit { (fonts.letterSpacing, fonts.fontSize) = (fit.letterSpacing, fit.fontSize ?? fonts.fontSize) }
        let row = RowArrangement(content, fonts: fonts, width: width, wraps: !isAlternate)
        arranged = (row, typesetter.generation)
        knownInkOverflow = nil
        return row
    }

    /// 备用屏的流式行比容器宽时收紧字距，收得太狠就改缩字号（fitAltRows 对单独一行做的事）
    public func fitToWidth() {
        guard isAlternate, !content.isAnchored else { return }
        let natural = scrollWidth, box = clientWidth
        guard natural > box else { return }
        // 锁了宽度的符号格既不跟随字距，也不随整行的字号缩小
        var fixed = 0.0
        var glyphs = RowContentBuilder.codepointCount(text)
        if case .flow(let nodes) = content.layout {
            for case .symbol(let text, _, let width?, _) in nodes {
                fixed += typesetter.css(typesetter.length(width))
                glyphs -= RowContentBuilder.codepointCount(text)
            }
        }
        // 用没收字距时的宽度算缩放，只缩放可伸缩的部分
        let fontSize = typesetter.metrics.fontSize
        let shrunk = JSNumber.rounded(fontSize * (max(0, Double(box) - fixed) / (Double(natural) - fixed + 1)), 2)
        let spacing = glyphs > 1 ? Double(box - natural - 1) / Double(glyphs - 1) : -.infinity
        if -spacing <= typesetter.metrics.columnWidth / 3 {
            fit = (JSNumber.rounded(spacing, 2), nil)
            discardArrangement()
            guard scrollWidth > box else { return }
        }
        fit = (0, shrunk)
        discardArrangement()
    }

    /// Element.clientWidth / scrollWidth，都是整数 CSS px
    var clientWidth: Int { typesetter.wholeCSS(width) }
    private var scrollWidth: Int { typesetter.wholeCSS(max(width, arrangement.contentRight)) }

    /// 上下外边距（折叠行为 0）
    public var margin: Double { content.isCollapsed ? 0 : RowTypesetter.rowMargin }
    /// border box 高度
    public var height: Double { typesetter.css(arrangement.height) }
    /// 内容的框伸出下边缘多少：字比行距高、光标往下挪的时候才有。原版的滚动高度把它算在内，
    /// 滚动区的内容高度要取「各行叠起来的高度」和「每一行的下边缘 + 这个值」里最大的（通常是最后一行说了算）
    public var overflowBelow: Double {
        // 备用屏的行 overflow: hidden，伸不出去
        if isAlternate { return 0 }
        let row = arrangement
        let bottom = max(row.contentBottom, cursor?.frame.bottom ?? .zero, preedit.map { $0.frame.y + $0.block.layout.contentBottom } ?? .zero)
        return max(0, typesetter.css(bottom - row.height))
    }
    /// 一行的行距：折叠行是整行距，其余是行盒高度
    public var pitch: Double { content.isCollapsed ? typesetter.collapsedLineHeight : typesetter.metrics.lineBoxHeight }

    /// 整行的框，设备像素，左上角在 (x, y)
    func frame(x: Int, y: Int) -> LayoutRect { LayoutRect(x: LayoutUnit(x), y: LayoutUnit(y), width: width, height: arrangement.height) }

    // MARK: 文字

    var rowText: RowText {
        if let cachedText { return cachedText }
        let made = RowText(content)
        cachedText = made
        return made
    }

    /// 行里看得见的文字（空行为空）
    public var text: [UInt16] { rowText.text }

    /// 行里最后一个位置，空行是垫的那个 U+00A0 之后
    public var endPosition: RowPosition { RowText(content, includesFiller: true).end }

    /// 选区落在这一行里的文字（原版 rowSelectedText；空行为空）
    public func text(in selection: RowOverlay.Selection) -> [UInt16] {
        let text = rowText
        let from = selection.start.map(text.index) ?? 0, to = selection.end.map(text.index) ?? text.text.count
        return from < to && text.nodeCount > 0 ? Array(text.text[from..<to]) : []
    }
}
