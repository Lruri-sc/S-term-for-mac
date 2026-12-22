import CICU

/// 一段文字里哪些位置可以折行，规则等于 `white-space: pre-wrap; word-break: break-all`
/// （Blink 的 LazyLineBreakIterator）。所有下标都是整段文字里的 UTF-16 下标。
final class BreakOpportunities {
    enum Mode {
        case breakAll
        /// 一行里一个断点都没有时的兜底（overflow-wrap: break-word）：字素之间都能断
        case anywhere
    }

    let text: [UInt16]
    var mode = Mode.breakAll
    /// 当前行的起点。之前的文字对断行没有影响
    private(set) var lineStart = 0

    private var lineIterator: TextIterator?
    private var characterIterator: TextIterator?

    init(_ text: [UInt16]) { self.text = text }

    func beginLine(at offset: Int) {
        guard offset != lineStart else { return }
        lineStart = offset
        lineIterator = nil
        characterIterator = nil
    }

    // MARK: - 查询

    /// offset 处或之后的第一个断点；没有就是 end
    func next(from offset: Int, end: Int) -> Int {
        if mode == .breakAll { return nextBreakAll(from: offset, end: end) }
        if characterIterator == nil { characterIterator = TextIterator(UBRK_CHARACTER, text, from: lineStart) }
        let position = offset - lineStart
        return characterIterator?.following(position > 0 ? position - 1 : 0).map { $0 + lineStart } ?? text.count
    }

    /// offset 处或之前的最后一个断点；没有就是 start
    func previous(from offset: Int, start: Int) -> Int {
        var position = min(offset, text.count)
        var end = min(position + 2, text.count)                       // 多看两个单元，保证至少有一个完整码点
        while position > start {
            if next(from: position, end: end) == position { return position }
            end = position
            position -= 1
            if position > 0, text[position] & 0xfc00 == 0xdc00, text[position - 1] & 0xfc00 == 0xd800 { position -= 1 }
        }
        return start
    }

    func isBreakable(_ offset: Int) -> Bool { next(from: offset, end: min(offset + 1, text.count)) == offset }

    /// 折行时能悬在行尾的空白
    @inline(__always) static func isSpace(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 || c == 0x0a }
    /// 同上，再加全角空格
    @inline(__always) static func isHangable(_ c: UInt16) -> Bool { isSpace(c) || c == 0x3000 }

    // MARK: - break-all

    private enum FastAnswer { case no, yes, unknown }

    private func nextBreakAll(from offset: Int, end: Int) -> Int {
        text.withUnsafeBufferPointer { text in
            var last: UInt16 = offset > lineStart ? text[offset - 1] : 0
            var lastLast: UInt16 = offset > lineStart + 1 ? text[offset - 2] : 0
            var lastClass = LineBreakClass.of(lastLast, last)
            var icuBreak = 0
            var i = offset
            while i < end {
                let current = text[i]
                defer { i += 1; lastLast = last; last = current }
                if BreakOpportunities.isSpace(current) { continue }
                let afterSpace = i > lineStart && BreakOpportunities.isSpace(last)
                if afterSpace { return i }
                let fast = BreakOpportunities.fastAnswer(lastLast, last, current)
                if fast == .yes { return i }
                if current & 0xfc00 != 0xd800 {
                    let cls = LineBreakClass.of(last, current)
                    if LineBreakClass.breakAllAllows(lastClass, cls, current) { return i > offset && current & 0xfc00 == 0xdc00 ? i - 1 : i }
                    if cls != LineBreakClass.combiningMark { lastClass = cls }
                }
                if fast == .no { continue }
                if icuBreak < i || icuBreak == 0 {
                    if i <= lineStart { continue }
                    if lineIterator == nil { lineIterator = TextIterator(UBRK_LINE, self.text, from: lineStart) }
                    guard let lineIterator else { continue }
                    icuBreak = lineIterator.following(i - 1 - lineStart).map { $0 + lineStart } ?? end
                }
                if i == icuBreak { return i }
            }
            return end
        }
    }

    @inline(__always) private static func fastAnswer(_ lastLast: UInt16, _ last: UInt16, _ current: UInt16) -> FastAnswer {
        if last < BreakPairTable.first || current < BreakPairTable.first { return .no }
        if last == 0x2d {
            if current > 0x7f { return .unknown }
            // "-5" 的减号不能和数字断开，"abc-123" 可以
            if current >= 0x30 && current <= 0x39 { return isAlphanumeric(lastLast) ? .yes : .no }
        }
        if BreakPairTable.covers(last, current) { return BreakPairTable.shared.canBreak(last, current) ? .yes : .no }
        return .unknown
    }

    @inline(__always) private static func isAlphanumeric(_ c: UInt16) -> Bool {
        (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a)
    }
}

/// UAX #14 的断行类别，和 break-all 额外放开的那些组合
enum LineBreakClass {
    // 取值见 ICU 的 ULineBreak
    static let combiningMark = 9
    private static let breakAfter = 4
    private static let alphabetic = 2
    private static let property: Int32 = 0x1008                       // UCHAR_LINE_BREAK

    private static let latin: [UInt8] = (0..<256).map { UInt8(truncatingIfNeeded: u_getIntPropertyValue(Int32($0), property)) }

    static func of(_ last: UInt16, _ c: UInt16) -> Int {
        if c == 0x2b { return alphabetic }                              // break-all 下加号按字母算（沿袭 IE）
        if c < 256 { return Int(latin[Int(c)]) }
        var cp = Int32(c)
        if last & 0xfc00 == 0xd800 && c & 0xfc00 == 0xdc00 { cp = 0x10000 + (Int32(last) - 0xd800) << 10 + (Int32(c) - 0xdc00) }
        return Int(u_getIntPropertyValue(cp, property))
    }

    static func breakAllAllows(_ last: Int, _ next: Int, _ c: UInt16) -> Bool {
        guard last < extra.count, next < 40, extra[last] >> (39 - UInt64(next)) & 1 != 0 else { return false }
        return next != breakAfter || c == 0x7c
    }

    /// 下标是前一个字的类别；每行 40 位，从高到低对应后一个字的类别 0...39
    private static let extra: [UInt64] = {
        var rows = [UInt64](repeating: 0, count: 42)
        let letters: UInt64 = 0b01101000_00000100_00011010_10000000_00000010
        for cls in [1, 2, 4, 19, 24, 27, 38] { rows[cls] = letters }     // AI AL BA NU SA SY HL
        rows[36] = 0b01101000_00000100_00010010_10000000_00000010         // CP
        rows[8] = 0b01101000_00000100_00010010_00000000_00000010          // CL
        for cls in [11, 21] { rows[cls] = 0b01101000_00000100_00010110_00000000_00000010 }   // EX PO
        rows[16] = 0b01101000_00000100_00010000_00000000_00000010         // IS
        rows[13] = 0b00000000_00000000_00010000_00000000_00000000         // HY
        rows[22] = 0b00000000_00000000_00000100_00000000_00000000         // PR
        return rows
    }()
}

/// ubrk_* 的薄包装。迭代器引用着文字的缓冲区，两者一起保活
private final class TextIterator {
    private let handle: OpaquePointer
    private let storage: UnsafeMutableBufferPointer<UInt16>

    init?(_ type: Int, _ text: [UInt16], from start: Int) {
        let count = text.count - start
        storage = .allocate(capacity: max(count, 1))
        for i in 0..<count { storage[i] = text[start + i] }
        var status: Int32 = 0
        guard let opened = ubrk_open(Int32(type), BreakLocale.lineBreaking, storage.baseAddress, Int32(count), &status), status <= 0 else {
            storage.deallocate()
            return nil
        }
        handle = opened
    }

    deinit {
        ubrk_close(handle)
        storage.deallocate()
    }

    func following(_ offset: Int) -> Int? {
        let result = ubrk_following(handle, Int32(offset))
        return result == Int32(UBRK_DONE) ? nil : Int(result)
    }
}
