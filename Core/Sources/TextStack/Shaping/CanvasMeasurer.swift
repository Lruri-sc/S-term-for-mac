/// canvas 2D 的 measureText（对应 Blink 的 PlainTextNode）：空白先统一掉，再切成词，一个词一个词单独整形。
/// 词和词之间没有字距，所以和排版出来的宽度不一定相等。
final class CanvasMeasurer {
    private struct Word: Hashable {
        let text: [UInt16]
        let isRightToLeft: Bool
        /// 整条文字都是单字节字符，词就直接当拉丁文；否则数字、标点有自己的文种，字距可能不同
        let isSingleByte: Bool
    }

    /// 屏幕上出现过的词没有上限，存满就清空重来
    private static let capacity = 8192

    private let group: FontGroup
    private let shaper: TextShaper
    private var wordWidths: [Word: Float] = [:]

    init(_ group: FontGroup, shaper: TextShaper) {
        self.group = group
        self.shaper = shaper
    }

    func width(of text: [UInt16]) -> Double {
        let normalized = CanvasMeasurer.normalized(text)
        let isSingleByte = normalized == text && text.allSatisfy { $0 <= 0xFF }
        var total: Float = 0
        for run in CanvasMeasurer.directionalRuns(original: text) {
            for range in WordSegmenter.words(in: normalized, run.range, isRightToLeft: run.isRightToLeft) {
                total += width(of: Word(text: Array(normalized[range]), isRightToLeft: run.isRightToLeft, isSingleByte: isSingleByte))
            }
        }
        return Double(total)
    }

    private func width(of word: Word) -> Float {
        if let known = wordWidths[word] { return known }
        let text = word.text
        let segments = word.isSingleByte ? [RunSegmenter.whole(text)] : RunSegmenter.split(text)
        let width = shaper.shape(text, 0..<text.count, segments: segments, with: group, options: TextShaper.Options(isRightToLeft: word.isRightToLeft)).width
        if wordWidths.count >= CanvasMeasurer.capacity { wordWidths.removeAll(keepingCapacity: true) }
        wordWidths[word] = width
        return width
    }

    // MARK: 预处理

    private static func normalized(_ text: [UInt16]) -> [UInt16] {
        text.map { unit in
            switch unit {
            case 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20: return 0x20
            case 0xAD, 0x200B, 0x200E, 0x200F, 0x202A...0x202E, 0xFEFF, 0xFFFC: return 0x200B
            default: return unit
            }
        }
    }

    private static func directionalRuns(original text: [UInt16]) -> [(range: Range<Int>, isRightToLeft: Bool)] {
        let whole = [(range: 0..<text.count, isRightToLeft: false)]
        guard text.contains(where: BidirectionalText.mayBeRightToLeft) else { return whole }
        return BidirectionalText.visualRuns(of: text) ?? whole
    }
}
