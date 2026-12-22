/// 把一段文字按字体列表整形（对应 Blink 的 HarfBuzzShaper）
final class TextShaper {
    struct Options {
        var isRightToLeft = false
        /// 设备像素
        var letterSpacing: Float = 0
        var edges = PunctuationTrimmer.Edges()
    }

    private let languages: [UInt32]
    private let buffer = ShapingBuffer()
    /// 折行时同一段文字要反复整形其中的小片，切段的结果留着
    private var segmentedText: [UInt16] = []
    private var segments: [TextSegment] = []

    init(locale: TextLocale) { languages = locale.openTypeLanguages }

    /// `range` 以外的文字只当上下文
    func shape(_ text: [UInt16], _ range: Range<Int>, with group: FontGroup, options: Options) -> ShapeResult {
        if text != segmentedText {
            segments = RunSegmenter.segments(of: text)
            segmentedText = text
        }
        return shape(text, range, segments: segments, with: group, options: options)
    }

    func shape(_ text: [UInt16], _ range: Range<Int>, segments: [TextSegment], with group: FontGroup, options: Options) -> ShapeResult {
        var result = ShapeResult(start: range.lowerBound, end: range.upperBound, isRightToLeft: options.isRightToLeft)
        for var segment in segments where segment.start < range.upperBound && segment.end > range.lowerBound {
            segment.start = max(segment.start, range.lowerBound)
            segment.end = min(segment.end, range.upperBound)
            var shaper = SegmentShaper(text: text, range: range, segment: segment, group: group, options: options, languages: languages, buffer: buffer)
            shaper.run(into: &result)
        }
        if options.letterSpacing != 0 { result.addLetterSpacing(fixed16(options.letterSpacing), text) }
        return result
    }
}

extension ShapeResult {
    /// 按画出来的先后插进去；回退字体的那几截是后来才补上的
    mutating func insert(_ run: ShapedRun) {
        width += run.width
        let previous = runs.lastIndex { isRightToLeft ? $0.start > run.start : $0.start < run.start }
        runs.insert(run, at: previous.map { $0 + 1 } ?? 0)
    }

    /// `offsets` 从小到大。只要有一个找不到对应的字形，后面的就都不标了——Blink 如此
    mutating func markUnsafeToBreak(_ offsets: [Int]) {
        var remaining = (isRightToLeft ? offsets.reversed() : offsets)[...]
        for i in runs.indices {
            for glyph in runs[i].characters.indices {
                guard let offset = remaining.first else { return }
                guard offset >= runs[i].start && offset < runs[i].end else { break }
                if Int(runs[i].characters[glyph]) == offset {
                    runs[i].safeToBreak[glyph] = false
                    remaining.removeFirst()
                }
            }
        }
    }

    /// 字距加在每个字符的最后一个字形后面
    fileprivate mutating func addLetterSpacing(_ spacing: Int32, _ text: [UInt16]) {
        width = 0
        for i in runs.indices {
            var total: Int64 = 0
            let count = runs[i].glyphs.count
            for glyph in 0..<count {
                let character = runs[i].characters[glyph]
                let isLastOfCharacter = glyph + 1 == count || runs[i].characters[glyph + 1] != character
                let unit = UInt32(text[Int(character)])
                if isLastOfCharacter, !CharacterRules.isZeroWidth(unit), !runs[i].isCursive || CharacterRules.isSpace(unit) {
                    runs[i].advances[glyph] &+= spacing
                }
                total += Int64(runs[i].advances[glyph])
            }
            runs[i].width = Float(total) / 65536
            width += runs[i].width
        }
    }
}
