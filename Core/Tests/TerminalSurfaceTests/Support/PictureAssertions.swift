import CoreGraphics
import ImageIO
import Raster
import XCTest

/// 画布和截图比。`tolerance`：允许多少个像素差得看得出来（超过 8 级）；再小的差别是取整方式不同，肉眼看不出来
func assertPicture(_ canvas: Canvas, matches url: URL, tolerance: Int, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
    let image = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }, "读不出 \(url.path)", file: file, line: line)
    let expected = try XCTUnwrap(Canvas(image), file: file, line: line)
    guard canvas.width == expected.width, canvas.height == expected.height else {
        return XCTFail("\(name)：\(canvas.width)×\(canvas.height)，应为 \(expected.width)×\(expected.height)", file: file, line: line)
    }
    var count = 0, largest = 0
    var area = CGRect.null
    for y in 0..<canvas.height {
        let a = canvas.memory.advanced(by: y * canvas.bytesPerRow).assumingMemoryBound(to: UInt8.self)
        let b = expected.memory.advanced(by: y * expected.bytesPerRow).assumingMemoryBound(to: UInt8.self)
        for x in 0..<canvas.width {
            let difference = (0..<3).reduce(0) { max($0, abs(Int(a[x * 4 + $1]) - Int(b[x * 4 + $1]))) }
            guard difference > 8 else { continue }
            count += 1
            largest = max(largest, difference)
            area = area.union(CGRect(x: x, y: y, width: 1, height: 1))
        }
    }
    XCTAssertLessThanOrEqual(count, tolerance, "\(name)：\(count) 个像素不同，最多差 \(largest) 级，都在 \(area) 里", file: file, line: line)
}
