import CICU

/// 混排从左到右、从右到左文字时的分段（对应 Blink 的 BidiParagraph，段落方向固定从左到右）
enum BidirectionalText {
    /// 粗筛：肯定不影响方向的字返回 false
    static func mayBeRightToLeft(_ unit: UInt16) -> Bool {
        switch unit {
        case 0..<0x590, 0x200B, 0x2010...0x2029, 0x206A...0xD7FF, 0xFF00...0xFFFF: return false
        default: return true
        }
    }

    /// 各段按画出来的先后排；整段都是从左到右时返回 nil
    static func visualRuns(of text: [UInt16]) -> [(range: Range<Int>, isRightToLeft: Bool)]? {
        guard let bidi = ubidi_open() else { return nil }
        defer { ubidi_close(bidi) }
        var status: Int32 = 0
        return text.withUnsafeBufferPointer { buffer -> [(range: Range<Int>, isRightToLeft: Bool)]? in
            ubidi_setPara(bidi, buffer.baseAddress!, Int32(buffer.count), 0, nil, &status)
            guard status <= 0, ubidi_getDirection(bidi) != 0 else { return nil }
            var runs: [Range<Int>] = [], levels: [UInt8] = []
            var start: Int32 = 0
            while start < Int32(buffer.count) {
                var end: Int32 = 0, level: UInt8 = 0
                ubidi_getLogicalRun(bidi, start, &end, &level)
                runs.append(Int(start)..<Int(end))
                levels.append(level)
                start = end
            }
            var order = [Int32](repeating: 0, count: runs.count)
            ubidi_reorderVisual(levels, Int32(levels.count), &order)
            return order.map { (runs[Int($0)], levels[Int($0)] & 1 != 0) }
        }
    }
}
