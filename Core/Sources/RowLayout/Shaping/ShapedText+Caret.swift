import CICU

/// 字符下标和横坐标互相换算：光标、选区、命中测试都靠它。
/// 一个字形可能盖着好几个字符（连字、组合字符），这时按字素平分字形的宽度。
extension ShapedText {
    /// 下标落在一个字素中间时算到哪一头
    enum MidCluster { case start, end }

    /// offset 前面那个插入点离段的左边多远，设备像素
    func caretPosition(_ offset: Int, in text: [UInt16], midCluster: MidCluster) -> Float {
        var remaining = offset - start
        // 从右到左的段：字符按逻辑顺序数，字形截按从左到右排，换成从左边数
        if isRTL && remaining < count { remaining = count - remaining - 1 }
        var x: Float = 0
        for run in runs {
            let length = run.end - run.start
            if remaining < length { return caretPosition(remaining, inRun: run, text, midCluster) + x }
            remaining -= length
            x += run.width
        }
        return offset == end && !isRTL ? width : 0
    }

    /// 离 x 最近的插入点
    func caretOffset(nearest x: Float, in text: [UInt16]) -> Int {
        if x <= 0 { return isRTL ? end : start }
        var left: Float = 0
        for run in runs {
            let inside = x - left
            if inside >= 0 && inside < run.width {
                let hit = character(at: inside, inRun: run, text)
                return inside - hit.origin <= hit.advance / 2 ? hit.left : hit.right
            }
            left += run.width
        }
        return isRTL ? start : end
    }

    // MARK: - 单独一截

    /// 对应同一批字符的一组字形
    private struct GlyphGroup {
        var start: Int
        var end: Int
        var origin: Int64 = 0
        var advance: Int64 = 0
    }

    private func caretPosition(_ visualOffset: Int, inRun run: Run, _ text: [UInt16], _ midCluster: MidCluster) -> Float {
        let length = run.end - run.start
        let offset = isRTL ? length - visualOffset - 1 : visualOffset
        var group = isRTL ? GlyphGroup(start: length, end: length) : GlyphGroup(start: 0, end: length)
        for i in run.glyphs {
            let character = Int(run.storage.characters[i]) - run.start
            let advance = Int64(run.storage.advances[i])
            if group.start == character { group.advance += advance; continue }
            if isRTL {
                if group.start <= offset && offset < group.end { break }
                group.end = group.start
            } else {
                if group.start <= offset && offset < character { group.end = character; break }
                group.end = length
            }
            group.start = character
            group.origin += group.advance
            group.advance = advance
        }

        var isAtStart = offset == group.start
        if group.end - group.start > 1 {
            let clusters = GraphemeIndex(text, run.start, run.end)
            let graphemes = clusters.count(group.start, group.end)
            if graphemes > 1 {
                let next = offset == length ? offset : offset + 1
                let before = clusters.count(group.start, next) - 1
                if offset > 0 { isAtStart = clusters.count(offset - 1, next) != 1 }
                group.advance /= Int64(graphemes)
                group.origin += group.advance * Int64(isRTL ? graphemes - before - 1 : before)
            }
        }
        if midCluster == .end && !isAtStart { group.origin += isRTL ? -group.advance : group.advance }
        // 从右到左的字符，插入点在字形右边
        if isRTL { group.origin += group.advance }
        return Float(group.origin) / 65536
    }

    /// x 压着哪个字：左右两侧的插入点、左边缘、宽度
    private func character(at x: Float, inRun run: Run, _ text: [UInt16]) -> (left: Int, right: Int, origin: Float, advance: Float) {
        let length = run.end - run.start
        var from = isRTL ? length : 0, to = length
        var origin: Float = 0, advance: Float = 0
        for i in run.glyphs {
            let character = Int(run.storage.characters[i]) - run.start
            let width = Float(run.storage.advances[i]) / 65536
            if from == character { advance += width; continue }
            if origin + advance > x {
                if !isRTL { to = character }
                break
            }
            if isRTL { to = from }
            from = character
            origin += advance
            advance = width
        }
        if to - from > 1 {
            let graphemes = GraphemeIndex(text, run.start, run.end).count(from, to)
            if graphemes > 1 {
                let unit = advance / Float(graphemes)
                let step = Int(((x - origin) / unit).rounded(.down))
                let size = (to - from) / graphemes
                origin += unit * Float(step)
                if isRTL { to -= step; from = to - size } else { from += step; to = from + size }
                advance = unit
            }
        }
        return isRTL ? (run.start + to, run.start + from, origin, advance) : (run.start + from, run.start + to, origin, advance)
    }
}

/// 一截文字里每个字符属于第几个字素
private struct GraphemeIndex {
    private var indexes: [Int32] = []

    init(_ text: [UInt16], _ start: Int, _ end: Int) {
        guard end > start else { return }
        indexes.reserveCapacity(end - start)
        text.withUnsafeBufferPointer { buffer in
            var status: Int32 = 0
            guard let iterator = ubrk_open(Int32(UBRK_CHARACTER), nil, buffer.baseAddress! + start, Int32(end - start), &status) else { return }
            defer { ubrk_close(iterator) }
            var index: Int32 = 0
            var boundary = ubrk_next(iterator)
            while boundary != Int32(UBRK_DONE) {
                while indexes.count < Int(boundary) { indexes.append(index) }
                index += 1
                boundary = ubrk_next(iterator)
            }
        }
        while indexes.count < end - start { indexes.append(indexes.last ?? 0) }
    }

    /// [from, to) 里有几个字素
    func count(_ from: Int, _ to: Int) -> Int {
        from < indexes.count && to > from ? Int(indexes[to - 1] - indexes[from]) + 1 : 0
    }
}
