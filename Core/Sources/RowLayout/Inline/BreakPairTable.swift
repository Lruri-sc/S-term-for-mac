import CICU

/// Latin-1 字符两两之间能不能折行。Blink 在编译期用 ICU 生成整张表、再为 ASCII 打上兼容旧浏览器的补丁；
/// 这里 ASCII 部分启动时按同样的补丁直接算出来，带重音字母的部分用到哪一对才问一次 ICU。
struct BreakPairTable {
    static let first: UInt16 = 0x21
    static let last: UInt16 = 0xff
    private static let asciiEnd: UInt16 = 0x7f

    static let shared = BreakPairTable()

    private let ascii: [Bool]
    private let latin: LatinPairs

    private init() {
        ascii = BreakPairTable.makeASCII()
        latin = LatinPairs()
    }

    @inline(__always) static func covers(_ a: UInt16, _ b: UInt16) -> Bool { a <= last && b <= last }

    /// a、b 都要在 first...last 里
    func canBreak(_ a: UInt16, _ b: UInt16) -> Bool {
        if a <= BreakPairTable.asciiEnd && b <= BreakPairTable.asciiEnd { return ascii[Int(a) << 7 | Int(b)] }
        return latin.canBreak(a, b)
    }

    private static func makeASCII() -> [Bool] {
        var table = [Bool](repeating: false, count: 128 * 128)
        let all: ClosedRange<UInt8> = 0x21...0x7f
        func set(_ rows: ClosedRange<UInt8>, _ columns: ClosedRange<UInt8>, _ value: Bool) {
            for a in rows { for b in columns { table[Int(a) << 7 | Int(b)] = value } }
        }
        func only(_ c: Character) -> ClosedRange<UInt8> { c.asciiValue!...c.asciiValue! }
        // 后写的盖掉先写的，次序不能动
        for c: Character in ["(", "<", "[", "{"] { set(all, only(c), true) }
        set(only("-"), all, true)
        set(only("?"), all, true)
        set(only("-"), only("$"), false)
        set(all, only("!"), false)
        set(only("?"), only("\""), false)
        set(only("?"), only("'"), false)
        for c: Character in [")", ",", ".", "/"] { set(all, only(c), false) }
        set(only("-"), 0x30...0x39, false)
        for c: Character in [":", ";", "?", "]", "}"] { set(all, only(c), false) }
        for c: Character in ["$", "'", "(", "/", "<", "@", "[", "{", "\u{7f}"] { set(only(c), all, false) }
        for rows: ClosedRange<UInt8> in [0x30...0x39, 0x41...0x5a, 0x5e...0x60, 0x61...0x7a] { set(rows, all, false) }
        return table
    }

    /// 逐对问 ICU 并记住答案：整张表要开近五万次断行器，启动时算不起
    private final class LatinPairs {
        private var known = [UInt8](repeating: 0, count: 256 * 256)
        private var iterator: OpaquePointer?

        func canBreak(_ a: UInt16, _ b: UInt16) -> Bool {
            let key = Int(a) << 8 | Int(b)
            if known[key] == 0 { known[key] = ask(a, b) ? 2 : 1 }
            return known[key] == 2
        }

        private func ask(_ a: UInt16, _ b: UInt16) -> Bool {
            var status: Int32 = 0
            if iterator == nil { iterator = ubrk_open(Int32(UBRK_LINE), "en@lb=normal", nil, 0, &status) }
            guard let iterator, status <= 0 else { return false }
            return [a, b].withUnsafeBufferPointer { pair in
                ubrk_setText(iterator, pair.baseAddress, 2, &status)
                return status <= 0 && ubrk_isBoundary(iterator, 1) != 0
            }
        }
    }
}
