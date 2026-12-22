import CICU

/// 双向文字（希伯来文、阿拉伯文）。段落方向固定从左到右，分段和换序都交给 ICU
enum BidiParagraph {
    /// 按方向把整段文字分段，返回每段的终点和嵌套层级。全是从左到右时返回 nil，绝大多数行都是
    static func levelRuns(of text: [UInt16]) -> [(end: Int, level: UInt8)]? {
        guard text.contains(where: mayAffectDirection), direction(of: text) != leftToRight else { return nil }
        var runs: [(end: Int, level: UInt8)] = []
        analyze(text) { bidi in
            var start: Int32 = 0
            while start < Int32(text.count) {
                var end: Int32 = 0
                var level: UInt8 = 0
                ubidi_getLogicalRun(bidi, start, &end, &level)
                guard end > start else { break }
                runs.append((Int(end), level))
                start = end
            }
        }
        return runs.isEmpty ? nil : runs
    }

    /// 从左到右第 i 个位置放逻辑顺序里的第几个
    static func visualOrder(_ levels: [UInt8]) -> [Int] {
        var map = [Int32](repeating: 0, count: levels.count)
        ubidi_reorderVisual(levels, Int32(levels.count), &map)
        return map.map(Int.init)
    }

    static func isWhitespace(_ c: UInt16) -> Bool { u_charDirection(Int32(c)) == 9 }        // U_WHITE_SPACE_NEUTRAL

    private static let leftToRight: Int32 = 0                                                 // UBIDI_LTR

    /// 粗筛：希伯来 / 阿拉伯文字区、从右到左文种所在的代理区、方向控制符
    static func mayAffectDirection(_ c: UInt16) -> Bool {
        c >= 0x590 && (c < 0x900 || (c >= 0x200e && c <= 0x2069 && (c <= 0x200f || (c >= 0x202a && c <= 0x202e) || c >= 0x2066))
            || c == 0xd802 || c == 0xd803 || c == 0xd83a || c == 0xd83b || (c >= 0xfb1d && c <= 0xfdff) || (c >= 0xfe70 && c <= 0xfeff))
    }

    private static func direction(of text: [UInt16]) -> Int32 {
        var direction = leftToRight
        analyze(text) { direction = ubidi_getDirection($0) }
        return direction
    }

    private static func analyze(_ text: [UInt16], _ body: (OpaquePointer) -> Void) {
        guard let bidi = ubidi_open() else { return }
        defer { ubidi_close(bidi) }
        var status: Int32 = 0
        text.withUnsafeBufferPointer { buffer in
            ubidi_setPara(bidi, buffer.baseAddress, Int32(buffer.count), 0, nil, &status)
            if status <= 0 { body(bidi) }
        }
    }
}
