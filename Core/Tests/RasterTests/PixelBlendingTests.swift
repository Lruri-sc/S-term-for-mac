import Basics
import XCTest
@testable import Raster

/// 内层循环一次算好几个像素，这里拿照公式逐像素算的结果核对，特别是行尾凑不满一组的那几个
final class PixelBlendingTests: XCTestCase {
    private var random = SplitMix(state: 7)
    private let lengths = Array(1...20) + [33, 64]

    /// `src·a + dst·(1−a)`，`source` 预乘
    private func blended(_ source: SIMD4<Double>, scale: Double, over d: UInt32) -> SIMD4<Double> {
        source * scale + SIMD4<Double>(PixelBlending.channels(d)) * (1 - source.w / 255 * scale)
    }

    private func premultipliedPixel() -> UInt32 {
        let alpha = [0, 255, UInt32(random.next() % 256)][Int(random.next() % 3)]
        func channel() -> UInt32 { UInt32(random.next() % UInt64(alpha + 1)) }
        return PixelBlending.pack(SIMD4(channel(), channel(), channel(), alpha))
    }

    /// 在一行随机像素上跑 `body`：前 `count` 个应当是 `expected` 四舍五入的结果，后面的应当原封不动
    private func check(_ count: Int, _ body: (PixelBlending.Row) -> Void, expected: (_ i: Int, _ below: UInt32) -> SIMD4<Double>, file: StaticString = #filePath, line: UInt = #line) {
        let before = (0..<count + 16).map { _ in premultipliedPixel() }
        var row = before
        row.withUnsafeMutableBufferPointer { body($0.baseAddress!) }
        for i in 0..<count {
            let difference = SIMD4<Double>(PixelBlending.channels(row[i])) - expected(i, before[i])
            // 多出来的一点是定点数的误差
            XCTAssertLessThan(max(difference.max(), -difference.min()), 0.504, "长度 \(count) 的第 \(i) 个", file: file, line: line)
        }
        XCTAssertEqual(row[count...], before[count...], "写出了界", file: file, line: line)
    }

    func testFill() {
        for count in lengths {
            for opacity in [1, 0.6, 0.25] {
                let paint = PixelBlending.Paint(RGBA(200, 17, 90), opacity: opacity, in: .sRGB)
                check(count, { PixelBlending.fill($0, count, paint) }, expected: { self.blended(paint.components, scale: paint.alpha, over: $1) })
                check(count, { PixelBlending.fill($0, count, paint, coverage: 0.3) }, expected: { self.blended(paint.components, scale: paint.alpha * 0.3, over: $1) })
            }
        }
    }

    func testMask() {
        for count in lengths {
            for opacity in [1, 0.6] {
                let paint = PixelBlending.Paint(RGBA(3, 250, 128), opacity: opacity, in: .sRGB)
                let coverage = (0..<count + 8).map { _ in [0, 255, UInt8(random.next() % 256)][Int(random.next() % 3)] }
                let expected = { (i: Int, below: UInt32) in self.blended(paint.components, scale: paint.alpha * Double(coverage[i]) / 255, over: below) }
                // 后面还有地方可写时整块处理，没有时逐个来
                for writable in [count, count + 16] {
                    check(count, { PixelBlending.mask($0, stride: 0, coverage, bytesPerRow: 0, width: count, height: 1, paint, writable: writable) }, expected: expected)
                }
            }
        }
    }

    func testImage() {
        for count in lengths {
            let source = (0..<count).map { _ in premultipliedPixel() }
            for opacity in [1, 0.6] {
                check(count, { PixelBlending.image($0, source, count, opacity: opacity) }, expected: { self.blended(SIMD4<Double>(PixelBlending.channels(source[$0])), scale: opacity, over: $1) })
            }
        }
    }

    func testTile() {
        let source = (0..<5).map { _ in premultipliedPixel() }
        for count in lengths {
            check(count, { PixelBlending.tile($0, source, period: 5, from: 3, count, opacity: 1) }, expected: { self.blended(SIMD4<Double>(PixelBlending.channels(source[($0 + 3) % 5])), scale: 1, over: $1) })
        }
    }

    func testUnder() {
        for count in lengths {
            let background = (0..<count).map { _ in premultipliedPixel() | 0xFF00_0000 }
            check(count, { PixelBlending.under($0, count, background: background) }, expected: { self.blended(SIMD4<Double>(PixelBlending.channels($1)), scale: 1, over: background[$0]) })
            check(count, { PixelBlending.under($0, count, background: 0xFF12_3456) }, expected: { self.blended(SIMD4<Double>(PixelBlending.channels($1)), scale: 1, over: 0xFF12_3456) })
        }
    }

    /// 抖动跟着画布的列走，和这一段从哪一列开始无关
    func testDithered() {
        let color = SIMD4<Float>(40.3, 90.6, 10.2, 101.5)
        for count in lengths {
            for start in 0..<8 {
                check(count, { PixelBlending.dithered($0 - start, start..<start + count, 3, color) },
                      expected: { self.blended(SIMD4<Double>(GradientDither.apply(color, start + $0, 3)), scale: 1, over: $1) })
            }
        }
    }
}

private struct SplitMix {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
