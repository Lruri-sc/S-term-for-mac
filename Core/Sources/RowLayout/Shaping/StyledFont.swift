import Basics
import TextStack

/// 把 TextStack 的字体接到排版上
final class StyledFont: InlineFont {
    private let font: TextFont
    let size: Double
    let ascent: Int
    let descent: Int
    let spaceWidth: Double

    init(_ font: TextFont) {
        self.font = font
        size = font.size
        ascent = font.metrics.ascent
        descent = font.metrics.descent
        spaceWidth = Double(font.spaceWidth + font.letterSpacing)
    }

    /// 锚定行每一段都是单独整形的，框线两边的空格、反复出现的单词一屏有几百个，重画时又大多和上一帧一样
    private var known: [[UInt16]: ShapedText] = [:]
    private static let longestKept = 32, mostKept = 4096

    func shape(_ text: [UInt16], _ start: Int, _ end: Int, isRTL: Bool, edge: LineEdge) -> ShapedText {
        let isKept = start == 0 && end == text.count && end <= StyledFont.longestKept && !isRTL && edge == .none
        if isKept, let shaped = known[text] { return shaped }
        let shaped = ShapedText(font.shape(text, start, end, isRightToLeft: isRTL, isLineStart: edge == .start, trimsLineEnd: edge == .trimmedEnd))
        if isKept {
            if known.count >= StyledFont.mostKept { known.removeAll(keepingCapacity: true) }
            known[text] = shaped
        }
        return shaped
    }

    private(set) lazy var hyphen = ShapedText(font.hyphen)
}

private extension ShapedText {
    convenience init(_ result: ShapeResult) {
        self.init(start: result.start, end: result.end, isRTL: result.isRightToLeft, runs: result.runs.map { run in
            let storage = GlyphStorage(ids: run.glyphs, advances: run.advances, characters: run.characters, safeToBreak: run.safeToBreak, offsets: run.offsets)
            return Run(face: run.face, storage: storage, glyphs: run.glyphs.indices, start: run.start, end: run.end)
        })
    }
}
