/// 把 PTY 读到的字节流解码成码点，块与块之间截断的字符留到下一块再出。
/// 和 node 的 `StringDecoder('utf8')` 逐块一致：非法字节按 WHATWG 的规则换成 U+FFFD，BOM 原样保留。
public struct UTF8StreamDecoder {
    /// 上一块末尾没收全的字符
    private var partial: [UInt8] = []
    /// `partial` 还差几个字节
    private var missing = 0

    public init() {}

    /// 解码一块，码点接到 `output` 后面
    public mutating func decode(_ bytes: UnsafeRawBufferPointer, into output: inout [UInt32]) {
        var bytes = bytes[...]
        if missing > 0 {
            let needed = bytes.prefix(missing)
            let continuation = needed.prefix { $0 & 0xC0 == 0x80 }
            partial.append(contentsOf: continuation)
            bytes = bytes.dropFirst(continuation.count)
            // 后面接上来的不是延续字节：那个字符已经不可能完整了，就地收尾
            missing = continuation.count < needed.count ? 0 : missing - continuation.count
            if missing == 0 {
                partial.withUnsafeBytes { UTF8StreamDecoder.decodeWhole($0[...], into: &output) }
                partial.removeAll(keepingCapacity: true)
            }
        }
        guard !bytes.isEmpty else { return }

        let tail = UTF8StreamDecoder.incompleteTail(of: bytes)
        missing = tail.missing
        partial.append(contentsOf: bytes.suffix(tail.length))
        UTF8StreamDecoder.decodeWhole(bytes.dropLast(tail.length), into: &output)
    }

    /// 流结束：把剩下的半个字符也交出来（变成 U+FFFD）
    public mutating func finish(into output: inout [UInt32]) {
        partial.withUnsafeBytes { UTF8StreamDecoder.decodeWhole($0[...], into: &output) }
        partial.removeAll()
        missing = 0
    }

    /// 末尾是不是停在一个字符中间：已有几个字节、还差几个
    private static func incompleteTail(of bytes: Slice<UnsafeRawBufferPointer>) -> (length: Int, missing: Int) {
        var length = 0
        for byte in bytes.reversed() {
            guard byte >= 0x80 else { break }
            length += 1
            if byte & 0xC0 == 0x80 {
                if length >= 4 { break }
                continue
            }
            let expected = byte & 0xE0 == 0xC0 ? 2 : byte & 0xF0 == 0xE0 ? 3 : byte & 0xF8 == 0xF0 ? 4 : 0
            return length < expected ? (length, expected - length) : (0, 0)
        }
        return (0, 0)
    }

    private static func decodeWhole(_ slice: Slice<UnsafeRawBufferPointer>, into output: inout [UInt32]) {
        let bytes = UnsafeRawBufferPointer(rebasing: slice)
        let count = bytes.count
        var i = 0
        while i < count {
            // 终端输出绝大多数是 ASCII，8 个字节一组判断
            while i + 8 <= count, bytes.loadUnaligned(fromByteOffset: i, as: UInt64.self) & 0x8080_8080_8080_8080 == 0 {
                for k in i..<i + 8 { output.append(UInt32(bytes[k])) }
                i += 8
            }
            guard i < count else { break }
            let lead = bytes[i]
            i += 1
            if lead < 0x80 { output.append(UInt32(lead)); continue }

            // 第二个字节的合法范围随首字节而变（排除超长编码、代理区和 U+10FFFF 以上）
            var needed = 0
            var range: ClosedRange<UInt8> = 0x80...0xBF
            switch lead {
            case 0xC2...0xDF: needed = 1
            case 0xE0: needed = 2; range = 0xA0...0xBF
            case 0xED: needed = 2; range = 0x80...0x9F
            case 0xE1...0xEF: needed = 2
            case 0xF0: needed = 3; range = 0x90...0xBF
            case 0xF1...0xF3: needed = 3
            case 0xF4: needed = 3; range = 0x80...0x8F
            default: break
            }
            guard needed > 0 else { output.append(0xFFFD); continue }
            var scalar = UInt32(lead) & (0x3F >> UInt32(needed))
            while needed > 0, i < count, range.contains(bytes[i]) {
                scalar = scalar << 6 | UInt32(bytes[i] & 0x3F)
                i += 1
                needed -= 1
                range = 0x80...0xBF
            }
            // 中途断掉时，已经吃进来的合法前缀合起来算一个 U+FFFD
            output.append(needed == 0 ? scalar : 0xFFFD)
        }
    }
}
