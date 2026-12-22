import XCTest
@testable import Raster

extension Canvas {
    /// 0xAARRGGBB，预乘
    subscript(x: Int, y: Int) -> UInt32 {
        get { target.pixel(x, y).pointee }
        set { target.pixel(x, y).pointee = newValue }
    }
}

/// 两张图逐像素相同；不同时报出有多少个、差多少、第一个在哪
func assertSamePixels(_ actual: Canvas, _ expected: Canvas, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(actual.width, expected.width, file: file, line: line)
    XCTAssertEqual(actual.height, expected.height, file: file, line: line)
    var count = 0, largest = 0
    var first: (x: Int, y: Int)?
    for y in 0..<min(actual.height, expected.height) {
        for x in 0..<min(actual.width, expected.width) where actual[x, y] != expected[x, y] {
            count += 1
            first = first ?? (x, y)
            let a = SIMD4<Int>(truncatingIfNeeded: PixelBlending.channels(actual[x, y])), b = SIMD4<Int>(truncatingIfNeeded: PixelBlending.channels(expected[x, y]))
            largest = max(largest, (a &- b).max(), (b &- a).max())
        }
    }
    guard let first else { return }
    let detail = String(format: "%08x，应为 %08x", actual[first.x, first.y], expected[first.x, first.y])
    XCTFail("\(count) 个像素不同，最多差 \(largest)；第一个在 (\(first.x), \(first.y))：\(detail)", file: file, line: line)
}
