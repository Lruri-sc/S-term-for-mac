import Basics
import Raster
import TerminalHost
import XCTest
@testable import TerminalSurface

final class BackdropTests: XCTestCase {
    /// 图按读进来时的缩放比定大小：换到两倍屏上每个像素变成四个，换到一倍屏上隔一个取一个
    func testPictureFollowsTheScale() throws {
        let source = Canvas(width: 7, height: 5)
        for index in 0..<35 { source.memory.assumingMemoryBound(to: UInt32.self)[index] = 0xFF00_0000 | UInt32(index * 7) }
        let image = try XCTUnwrap(source.makeImage())
        for (loadedAt, shownAt) in [(1.0, 1.0), (1, 2), (2, 1), (1, 1.5)] {
            let viewport = Viewport(width: 20, height: 12, scale: shownAt), size = viewport.pixelSize
            let content = Backdrop.Content(viewport: viewport, colors: PageColors(ValidatedStyles(Settings()), window: .black), image: BackgroundImage(image, devicePixelRatio: loadedAt), paddingExtension: nil)
            guard case .canvas(let page) = Backdrop().backdrop(content, for: Canvas(width: size.width, height: size.height)) else { return XCTFail() }
            let width = Int((7 / loadedAt * shownAt).rounded()), height = Int((5 / loadedAt * shownAt).rounded())
            for y in 0..<size.height {
                for x in 0..<size.width {
                    let column = (2 * (x % width) + 1) * 7 / (2 * width), row = (2 * (y % height) + 1) * 5 / (2 * height)
                    XCTAssertEqual((page.memory + y * page.bytesPerRow).assumingMemoryBound(to: UInt32.self)[x], 0xFF00_0000 | UInt32((row * 7 + column) * 7), "\(loadedAt) → \(shownAt)，(\(x), \(y))")
                }
            }
        }
    }
}
