enum HebrewShaping {
    /// 老字体没有记号锚点，只有预先拼好的带点字母；标准规范化不会合成它们
    static func presentationForm(_ letter: UInt32, _ mark: UInt32) -> UInt32? {
        switch (letter, mark) {
        case (0x05D9, 0x05B4): return 0xFB1D
        case (0x05F2, 0x05B7): return 0xFB1F
        case (0x05D0, 0x05B7): return 0xFB2E
        case (0x05D0, 0x05B8): return 0xFB2F
        case (0x05D5, 0x05B9): return 0xFB4B
        case (0x05D0...0x05EA, 0x05BC):
            // 这几个字母没有带点的编码
            let missing: Set<UInt32> = [0x05D7, 0x05DD, 0x05DF, 0x05E2, 0x05E5]
            return missing.contains(letter) ? nil : 0xFB30 + letter - 0x05D0
        case (0xFB2A, 0x05BC): return 0xFB2C
        case (0xFB2B, 0x05BC): return 0xFB2D
        case (0x05D1, 0x05BF): return 0xFB4C
        case (0x05DB, 0x05BF): return 0xFB4D
        case (0x05E4, 0x05BF): return 0xFB4E
        case (0x05E9, 0x05C1): return 0xFB2A
        case (0xFB49, 0x05C1): return 0xFB2C
        case (0x05E9, 0x05C2): return 0xFB2B
        case (0xFB49, 0x05C2): return 0xFB2D
        default: return nil
        }
    }

    static func reorderMarks(_ buffer: ShapingBuffer, _ start: Int, _ end: Int) {
        var i = start + 2
        while i < end {
            let classes = [i - 2, i - 1, i].map { buffer.info[$0].combiningClass }
            if [20, 21].contains(classes[0]), [22, 23].contains(classes[1]), [25, 220].contains(classes[2]) {
                buffer.mergeClusters(i - 1, i + 1)
                swap(&buffer.info[i - 1], &buffer.info[i])
                break
            }
            i += 1
        }
    }
}
