import Foundation

/// 用几何图形画的字符：制表线、块元素、盲文点阵、Legacy Computing 的块、八分块。
/// 手写体里没有这些字形，回退字体又按全角渲染、上下也接不上，拼线框和像素画必然错位，
/// 所以不走字形，按格子比例直接画。
enum BlockShapes {
    /// 矩形，单位为格子比例
    struct UnitRect: Equatable { var x, y, w, h: Double }
    enum Diagonal: Equatable { case toTopRight, toBottomRight }

    enum Shape {
        /// 半透明铺满整格（░▒▓ 之类）
        case shade(Double)
        case rects([UnitRect])
        /// 制表线四条臂 [上, 右, 下, 左]：0 无 1 细 2 粗 3 双
        case box([UInt8])
        case braille(UInt8)
        case diagonals([Diagonal])
    }

    /// 需要钉在网格上的字符：制表 / 块元素、盲文、Legacy Computing、八分块
    @inline(__always) static func isAligned(_ cp: UInt32) -> Bool {
        if cp < 0x2500 { return false }
        return cp <= 0x259f || (cp >= 0x2800 && cp <= 0x28ff) || (cp >= 0x1fb00 && cp <= 0x1fbff) || (cp >= 0x1cd00 && cp <= 0x1cde5)
    }

    static func shape(of cp: UInt32) -> Shape? {
        if cp >= 0x2800 && cp <= 0x28ff { return .braille(UInt8(cp - 0x2800)) }
        return table[cp]
    }

    private static let table: [UInt32: Shape] = {
        var t: [UInt32: Shape] = [:]
        func rects(_ cp: UInt32, _ list: [[Double]]) { t[cp] = .rects(list.map { UnitRect(x: $0[0], y: $0[1], w: $0[2], h: $0[3]) }) }

        // 制表线（U+2500-257F）按 Unicode 语义逐个给出四条臂；虚线按实线画，圆角按直角画，
        // 斜线三个（表里是 ....）单独画
        let boxSpec = Array((
            "0101020210102020010102021010202001010202101020200110021001200220" +
            "0011001200210022110012002100220010011002200120021110121021101120" +
            "2120221012202220101110122011102120212012102220220111011202110212" +
            "0121012202210222110111021201120221012102220122021111111212111212" +
            "2111112121212112221111221221221212222122222122220101020210102020" +
            "0303303003100130033000130031003313003100330010033001300313103130" +
            "3330101330313033031301310333130331013303131331313333011000111001" +
            "1100............000110000100001000022000020000200201102001022010").utf8)
        for i in 0..<128 where boxSpec[i * 4] != UInt8(ascii: ".") {
            t[UInt32(0x2500 + i)] = .box((0..<4).map { boxSpec[i * 4 + $0] - UInt8(ascii: "0") })
        }
        t[0x2571] = .diagonals([.toTopRight])
        t[0x2572] = .diagonals([.toBottomRight])
        t[0x2573] = .diagonals([.toTopRight, .toBottomRight])

        // 块元素（U+2580-259F）
        rects(0x2588, [[0, 0, 1, 1]])
        rects(0x2580, [[0, 0, 1, 0.5]])
        rects(0x2584, [[0, 0.5, 1, 0.5]])
        rects(0x258c, [[0, 0, 0.5, 1]])
        rects(0x2590, [[0.5, 0, 0.5, 1]])
        rects(0x2594, [[0, 0, 1, 1 / 8]])
        rects(0x2595, [[7 / 8, 0, 1 / 8, 1]])
        rects(0x2596, [[0, 0.5, 0.5, 0.5]])
        rects(0x2597, [[0.5, 0.5, 0.5, 0.5]])
        rects(0x2598, [[0, 0, 0.5, 0.5]])
        rects(0x259d, [[0.5, 0, 0.5, 0.5]])
        rects(0x2599, [[0, 0, 0.5, 1], [0.5, 0.5, 0.5, 0.5]])
        rects(0x259a, [[0, 0, 0.5, 0.5], [0.5, 0.5, 0.5, 0.5]])
        rects(0x259b, [[0, 0, 1, 0.5], [0, 0.5, 0.5, 0.5]])
        rects(0x259c, [[0, 0, 1, 0.5], [0.5, 0.5, 0.5, 0.5]])
        rects(0x259e, [[0.5, 0, 0.5, 0.5], [0, 0.5, 0.5, 0.5]])
        rects(0x259f, [[0.5, 0, 0.5, 1], [0, 0.5, 0.5, 0.5]])
        for n in 1...7 {
            let f = Double(n) / 8
            rects(UInt32(0x2580 + n), [[0, 1 - f, 1, f]])          // ▁..▇ 下 n/8
            rects(UInt32(0x2590 - n), [[0, 0, f, 1]])              // ▏..▉ 左 n/8（n = 4 就是 ▌，覆盖成同一个形状）
        }
        for (cp, alpha) in [(0x2591, 0.25), (0x2592, 0.5), (0x2593, 0.75)] { t[UInt32(cp)] = .shade(alpha) }

        // Symbols for Legacy Computing（U+1FB00-1FBFF）里当像素画用的那部分。六分块按码点减 0x1FB00
        // 排的是位图序号（格 1 是最低位），跳过和块元素重复的左半列、右半列
        var index: UInt32 = 0
        for mask in 1..<63 where mask != 21 && mask != 42 {
            t[0x1fb00 + index] = .rects(blocks(mask, rows: 3))
            index += 1
        }
        for n in 2...7 {
            let f = Double(n - 1) / 8
            rects(UInt32(0x1fb70 + n - 2), [[f, 0, 1 / 8, 1]])
            rects(UInt32(0x1fb76 + n - 2), [[0, f, 1, 1 / 8]])
        }
        let e = 1.0 / 8
        rects(0x1fb7c, [[0, 0, e, 1], [0, 1 - e, 1, e]])
        rects(0x1fb7d, [[0, 0, e, 1], [0, 0, 1, e]])
        rects(0x1fb7e, [[1 - e, 0, e, 1], [0, 0, 1, e]])
        rects(0x1fb7f, [[1 - e, 0, e, 1], [0, 1 - e, 1, e]])
        rects(0x1fb80, [[0, 0, 1, e], [0, 1 - e, 1, e]])
        rects(0x1fb81, [[0, 0, 1, e], [0, 2 * e, 1, e], [0, 4 * e, 1, e], [0, 7 * e, 1, e]])
        for (i, n) in [2, 3, 5, 6, 7].enumerated() {
            let f = Double(n) / 8
            rects(UInt32(0x1fb82 + i), [[0, 0, 1, f]])
            rects(UInt32(0x1fb87 + i), [[1 - f, 0, f, 1]])
        }
        // 反色中阴影、棋盘格、粗横纹、斜纹：都按中阴影画
        for cp: UInt32 in [0x1fb90, 0x1fb95, 0x1fb96, 0x1fb97, 0x1fb98, 0x1fb99] { t[cp] = .shade(0.5) }

        // 八分块（U+1CD00-1CDE5）：2x4 的像素格，每个码点一个掩码，格 1 是最低位、行优先编号
        let octants = Array((
            "04060708090b0c0d0e1011121315161718191a1b1c1d1e1f2021222324252627" +
            "292a2b2c2d2e2f303132333435363738393a3b3c3d3e4142434445464748494a" +
            "4b4c4d4e4f51525354565758595b5c5d5e606162636465666768696a6b6c6d6e" +
            "6f707172737475767778797a7b7c7d7e7f8182838485868788898a8b8c8d8e8f" +
            "909192939495969798999a9b9c9d9e9fa1a2a3a4a6a7a8a9abacadaeb0b1b2b3" +
            "b4b5b6b7b8b9babbbcbdbebfc1c2c3c4c5c6c7c8c9cacbcccdcecfd0d1d2d3d4" +
            "d5d6d7d8d9dadbdcdddedfe0e1e2e3e4e5e6e7e8e9eaebecedeeeff1f2f3f4f6" +
            "f7f8f9fbfdfe").utf8)
        func hex(_ c: UInt8) -> Int { c <= UInt8(ascii: "9") ? Int(c - UInt8(ascii: "0")) : Int(c - UInt8(ascii: "a")) + 10 }
        for i in 0..<(octants.count / 2) {
            let mask = hex(octants[i * 2]) << 4 | hex(octants[i * 2 + 1])
            t[UInt32(0x1cd00 + i)] = .rects(blocks(mask, rows: 4))
        }
        return t
    }()

    /// 两列 rows 行的小方块，位图从最低位起逐行排
    private static func blocks(_ mask: Int, rows: Int) -> [UnitRect] {
        let height = 1 / Double(rows)
        return (0..<rows * 2).filter { mask & (1 << $0) != 0 }.map { bit in
            UnitRect(x: Double(bit % 2) * 0.5, y: Double(bit / 2) / Double(rows), w: 0.5, h: height)
        }
    }

    /// 制表线 -> 矩形。线宽按像素定，再分别换算到横纵两个方向
    static func boxRects(_ arms: [UInt8], cellWidth w: Double, cellHeight h: Double, fontSize: Double) -> [UnitRect] {
        let px = max(1, jsRound(fontSize / 14))
        let tx = min(0.5, px / w), ty = min(0.5, px / h)
        var out: [UnitRect] = []
        for i in 0..<4 where arms[i] != 0 {
            let heavy: Double = arms[i] == 2 ? 2 : 1
            for off in arms[i] == 3 ? [-1.0, 1.0] : [0.0] {
                if i == 0 || i == 2 {
                    let t = tx * heavy, x = 0.5 - t / 2 + off * tx
                    out.append(i == 0 ? UnitRect(x: x, y: 0, w: t, h: 0.5 + ty / 2) : UnitRect(x: x, y: 0.5 - ty / 2, w: t, h: 0.5 + ty / 2))
                } else {
                    let t = ty * heavy, y = 0.5 - t / 2 + off * ty
                    out.append(i == 3 ? UnitRect(x: 0, y: y, w: 0.5 + tx / 2, h: t) : UnitRect(x: 0.5 - tx / 2, y: y, w: 0.5 + tx / 2, h: t))
                }
            }
        }
        return out
    }

    /// JS 的 Math.round：恰好一半时朝正无穷
    @inline(__always) static func jsRound(_ v: Double) -> Double { (v + 0.5).rounded(.down) }
}
