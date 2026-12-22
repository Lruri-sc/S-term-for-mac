import Basics
import ImageIO
import XCTest
@testable import Raster

final class CanvasTests: XCTestCase {
    private let white: UInt32 = 0xFFFF_FFFF, black: UInt32 = 0xFF00_0000

    private func filled(_ width: Int, _ height: Int, _ color: RGBA = .white) -> Canvas {
        let canvas = Canvas(width: width, height: height)
        canvas.fill(canvas.bounds, color)
        return canvas
    }

    func testStartsTransparent() {
        XCTAssertEqual(Canvas(width: 2, height: 2)[1, 1], 0)
    }

    func testClipsNestAndRestore() {
        let canvas = filled(8, 8)
        canvas.withClip(PixelRect(x: 1, y: 1, width: 4, height: 4)) {
            canvas.withClip(PixelRect(x: 3, y: 3, width: 5, height: 5)) { canvas.fill(canvas.bounds, .black) }
            XCTAssertEqual(canvas.clip, PixelRect(x: 1, y: 1, width: 4, height: 4))
        }
        for y in 0..<8 { for x in 0..<8 { XCTAssertEqual(canvas[x, y], (3..<5).contains(x) && (3..<5).contains(y) ? black : white) } }
        canvas.withClip(PixelRect(x: 20, y: 0, width: 4, height: 4)) { XCTFail("裁剪为空时不该执行") }
    }

    /// 叠在一起的两块先合成一层，再一起变淡：重叠处不会比别处深
    func testGroupFadesAsWhole() {
        let canvas = filled(3, 1)
        canvas.withGroup(in: canvas.bounds, opacity: 0.5) {
            canvas.fill(PixelRect(x: 0, y: 0, width: 2, height: 1), .black)
            canvas.fill(PixelRect(x: 1, y: 0, width: 2, height: 1), .black)
        }
        XCTAssertEqual([canvas[0, 0], canvas[1, 0], canvas[2, 0]], [0xFF80_8080, 0xFF80_8080, 0xFF80_8080])
    }

    func testGroupCutsWhatFallsOutside() {
        let canvas = filled(4, 1)
        canvas.withGroup(in: PixelRect(x: 1, y: 0, width: 2, height: 1), opacity: 0.5) {
            canvas.withGroup(in: canvas.bounds, opacity: 0.5) { canvas.fill(canvas.bounds, .black) }
        }
        // 里层先存成 8 位的 128，外层再减半
        XCTAssertEqual((0..<4).map { canvas[$0, 0] }, [white, 0xFFBF_BFBF, 0xFFBF_BFBF, white])
    }

    func testPaintLayerPutsBackdropUnderneath() {
        let canvas = filled(3, 1, .black), below = filled(3, 1, RGBA(10, 20, 30))
        canvas.paintLayer(in: PixelRect(x: 0, y: 0, width: 2, height: 1), over: .canvas(below)) {
            canvas.fill(PixelRect(x: 1, y: 0, width: 2, height: 1), .white)
        }
        XCTAssertEqual((0..<3).map { canvas[$0, 0] }, [0xFF0A_141E, white, black])
        canvas.paintLayer(in: canvas.bounds, over: .color(RGBA(rgb: 0x123456))) {}
        XCTAssertEqual((0..<3).map { canvas[$0, 0] }, [0xFF12_3456, 0xFF12_3456, 0xFF12_3456])
    }

    func testTranslucentColorIsStoredInEightBits() {
        let canvas = filled(1, 1)
        // 0.25 存成 64/255，不是 63.75/255
        canvas.fill(canvas.bounds, RGBA(0, 0, 0, 0.25))
        XCTAssertEqual(canvas[0, 0], 0xFFBF_BFBF)
    }

    func testAntialiasedRect() {
        let canvas = filled(5, 1)
        canvas.fill(DeviceRect(x: 1.25, y: 0, width: 2.5, height: 1), .black)
        XCTAssertEqual((0..<5).map { canvas[$0, 0] & 255 }, [255, 64, 0, 64, 255])
        let whole = filled(5, 1)
        whole.fill(DeviceRect(x: 1, y: 0, width: 3, height: 1), .black)
        XCTAssertEqual((0..<5).map { whole[$0, 0] & 255 }, [255, 0, 0, 0, 255])
    }

    func testTileRepeatsInBothDirections() {
        let image = Canvas(width: 3, height: 2)
        for y in 0..<2 { for x in 0..<3 { image[x, y] = 0xFF00_0000 | UInt32(y * 3 + x + 1) } }
        let canvas = Canvas(width: 7, height: 5)
        canvas.tile(image, originX: -4, originY: 3, in: canvas.bounds)
        for y in 0..<5 { for x in 0..<7 { XCTAssertEqual(canvas[x, y], image[(x + 4) % 3, (y + 1) % 2]) } }
    }

    func testCopyStaysInsideBothCanvases() {
        let source = Canvas(width: 4, height: 4)
        for y in 0..<4 { for x in 0..<4 { source[x, y] = 0xFF00_0000 | UInt32(y * 4 + x) } }
        let canvas = Canvas(width: 4, height: 4)
        // 源矩形和目标位置都越界
        canvas.copy(from: source, PixelRect(x: -1, y: 2, width: 9, height: 9), toX: 1, y: -1)
        XCTAssertEqual(canvas[2, 0], source[0, 3])
        XCTAssertEqual(canvas[3, 0], source[1, 3])
        XCTAssertEqual(canvas[1, 0], 0)
        XCTAssertEqual(canvas[2, 1], 0)
    }

    func testForeignMemoryWithRowPadding() {
        var memory = [UInt32](repeating: 7, count: 6 * 3)
        memory.withUnsafeMutableBytes { bytes in
            let canvas = Canvas(memory: bytes.baseAddress!, bytesPerRow: 24, width: 4, height: 3)
            canvas.fill(PixelRect(x: -5, y: 1, width: 50, height: 1), .black)
        }
        XCTAssertEqual(memory, [7, 7, 7, 7, 7, 7, black, black, black, black, 7, 7, 7, 7, 7, 7, 7, 7])
    }

    func testImageRoundTrip() throws {
        let canvas = Canvas(width: 3, height: 2)
        for (i, pixel) in [0xFF12_3456, 0x8040_2010, 0, 0xFFFF_FFFF, 0xFF00_00FF, 0xFFAB_CDEF].enumerated() { canvas[i % 3, i / 3] = UInt32(pixel) }
        assertSamePixels(try XCTUnwrap(Canvas(try XCTUnwrap(canvas.makeImage()))), canvas)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(try XCTUnwrap(canvas.pngData()) as CFData, nil))
        assertSamePixels(try XCTUnwrap(Canvas(try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))), canvas)
    }
}
