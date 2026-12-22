/// 查找框里的文字。只有一段，选区不会伸到外面去
struct FieldText: SelectionSpace {
    let text: [UInt16]

    func start(of granularity: Granularity, at point: TextPoint<Int>) -> Int {
        switch granularity {
        case .character: return point.position
        case .word: return WordBoundaries(text).wordStart(at: point.position, side: side(at: point.position))
        case .paragraph: return 0
        }
    }

    func end(of granularity: Granularity, at point: TextPoint<Int>) -> Int {
        switch granularity {
        case .character: return point.position
        case .word: return WordBoundaries(text).wordEnd(at: point.position, side: side(at: point.position))
        case .paragraph: return text.count
        }
    }

    /// 点在最后一个字右边，选中的是最后一个词
    private func side(at offset: Int) -> WordBoundaries.Side { offset == text.count ? .previous : .next }

    func position(before position: Int) -> Int { max(0, position - 1) }
    func distance(from start: Int, to end: Int) -> Int { end - start }
}
