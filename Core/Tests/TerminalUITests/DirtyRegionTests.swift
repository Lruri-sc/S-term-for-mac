import Raster
import XCTest
@testable import TerminalUI

final class DirtyRegionTests: XCTestCase {
    func testAdjacentRowsBecomeOneRect() {
        var region = DirtyRegion()
        for row in 0..<20 { region.insert(PixelRect(x: 0, y: row * 57, width: 1600, height: 57)) }
        XCTAssertEqual(region.rects, [PixelRect(x: 0, y: 0, width: 1600, height: 20 * 57)])
    }

    func testDistantRectsStaySeparate() {
        var region = DirtyRegion()
        region.insert(PixelRect(x: 40, y: 10, width: 20, height: 40))
        region.insert(PixelRect(x: 900, y: 700, width: 20, height: 40))
        XCTAssertEqual(region.rects.count, 2)
    }

    func testEmptyRectIsIgnored() {
        var region = DirtyRegion()
        region.insert(PixelRect(x: 5, y: 5, width: 0, height: 9))
        XCTAssertTrue(region.isEmpty)
    }

    /// 随便怎么合并，放进去的每一块都必须还在，而且不会无限长下去
    func testNothingInsertedIsEverLost() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            var region = DirtyRegion()
            var inserted: [PixelRect] = []
            for _ in 0..<Int.random(in: 1...120, using: &random) {
                let rect = PixelRect(x: .random(in: 0..<500, using: &random), y: .random(in: 0..<500, using: &random),
                                     width: .random(in: 1..<200, using: &random), height: .random(in: 1..<60, using: &random))
                inserted.append(rect)
                region.insert(rect)
            }
            XCTAssertLessThanOrEqual(region.rects.count, 48)
            for rect in inserted {
                XCTAssertTrue(region.rects.contains { $0.x <= rect.x && $0.y <= rect.y && $0.right >= rect.right && $0.bottom >= rect.bottom })
            }
        }
    }
}
