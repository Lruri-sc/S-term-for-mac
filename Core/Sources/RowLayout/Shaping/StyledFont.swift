import Basics
import TextStack

/// 把 TextStack 的字体接到排版上
final class StyledFont: InlineFont {
    private let font: TextFont
    private let cache: ShapedTextCache
    private let number: Int
    let size: Double
    let ascent: Int
    let descent: Int
    let spaceWidth: Double

    init(_ font: TextFont, cache: ShapedTextCache) {
        self.font = font
        self.cache = cache
        number = cache.nextFontNumber()
        size = font.size
        ascent = font.metrics.ascent
        descent = font.metrics.descent
        spaceWidth = Double(font.spaceWidth + font.letterSpacing)
    }

    func shape(_ text: [UInt16], _ start: Int, _ end: Int, isRTL: Bool, edge: LineEdge) -> ShapedText {
        let isKept = start == 0 && end == text.count && end <= ShapedTextCache.longestKept && !isRTL && edge == .none
        let key = ShapedTextCache.Key(font: number, text: text)
        if isKept, let shaped = cache[key] { return shaped }
        let shaped = ShapedText(font.shape(text, start, end, isRightToLeft: isRTL, isLineStart: edge == .start, trimsLineEnd: edge == .trimmedEnd))
        if isKept { cache[key] = shaped }
        return shaped
    }

    private(set) lazy var hyphen = ShapedText(font.hyphen)
}

/// 整形过的短文字。锚定行每一段都是单独整形的，框线两边的空格、反复出现的单词一屏有几百个，重画时又大多和上一帧一样。
/// 所有字体合着放：每收一点字距、缩一点字号就是一款新字体，各放各的话总数就没有上限了
final class ShapedTextCache {
    struct Key: Hashable {
        let font: Int
        let text: [UInt16]
    }

    static let longestKept = 32, mostKept = 8192
    private var known: [Key: ShapedText] = [:]
    private var fontCount = 0
    var count: Int { known.count }

    /// 编号不重复用，换掉的字体留下的结果不会被后来的认错
    func nextFontNumber() -> Int {
        fontCount += 1
        return fontCount
    }

    subscript(key: Key) -> ShapedText? {
        get { known[key] }
        set {
            if known.count >= ShapedTextCache.mostKept { known.removeAll(keepingCapacity: true) }
            known[key] = newValue
        }
    }

    func removeAll() { known.removeAll() }
}

private extension ShapedText {
    convenience init(_ result: ShapeResult) {
        self.init(start: result.start, end: result.end, isRTL: result.isRightToLeft, runs: result.runs.map { run in
            let storage = GlyphStorage(ids: run.glyphs, advances: run.advances, characters: run.characters, safeToBreak: run.safeToBreak, offsets: run.offsets)
            return Run(face: run.face, storage: storage, glyphs: run.glyphs.indices, start: run.start, end: run.end)
        })
    }
}
