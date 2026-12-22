extension Array where Element == UInt16 {
    /// 码点转 UTF-16 追加到末尾（stringFromCodePoint）。孤立代理项原样保留，和 JS 字符串一致
    @inline(__always)
    mutating func append(codePoint: UInt32) {
        if codePoint > 0xFFFF {
            let offset = codePoint - 0x10000
            append(UInt16(truncatingIfNeeded: (offset >> 10) + 0xD800))
            append(UInt16(truncatingIfNeeded: (offset & 0x3FF) + 0xDC00))
        } else {
            append(UInt16(truncatingIfNeeded: codePoint))
        }
    }

    /// 一段码点转 UTF-16 追加到末尾（utf32ToString）
    mutating func append(codePoints data: UnsafePointer<UInt32>, _ start: Int, _ end: Int) {
        reserveCapacity(count + end - start)
        for i in start..<end {
            append(codePoint: data[i])
        }
    }
}

/// 把 JS 字符串（UTF-16）解码成码点（StringToUtf32）。
/// 代理对可以跨两次调用；配不上对的代理项当普通码点放行；U+FEFF 丢掉。
struct StringToUtf32 {
    /// 上一段末尾落单的高位代理项
    private var interim: UInt32 = 0

    var hasInterim: Bool { interim != 0 }

    /// 解码到 target，返回写了几个码点。target 至少要能放 input.count + 1 个
    mutating func decode(_ input: UnsafeBufferPointer<UInt16>, _ target: UnsafeMutablePointer<UInt32>) -> Int {
        let length = input.count
        if length == 0 { return 0 }

        var size = 0
        var i = 0

        if interim != 0 {
            let second = UInt32(input[i])
            i += 1
            if second >= 0xDC00 && second <= 0xDFFF {
                target[size] = (interim - 0xD800) * 0x400 + second - 0xDC00 + 0x10000
                size += 1
            } else {
                target[size] = interim
                target[size + 1] = second
                size += 2
            }
            interim = 0
        }

        while i < length {
            let code = UInt32(input[i])
            i += 1
            if code >= 0xD800 && code <= 0xDBFF {
                if i >= length {
                    interim = code
                    return size
                }
                let second = UInt32(input[i])
                i += 1
                if second >= 0xDC00 && second <= 0xDFFF {
                    target[size] = (code - 0xD800) * 0x400 + second - 0xDC00 + 0x10000
                    size += 1
                } else {
                    target[size] = code
                    target[size + 1] = second
                    size += 2
                }
                continue
            }
            if code == 0xFEFF { continue }
            target[size] = code
            size += 1
        }
        return size
    }
}
