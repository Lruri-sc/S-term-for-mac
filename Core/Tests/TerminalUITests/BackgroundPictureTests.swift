import AppKit
import Raster
import XCTest
@testable import TerminalUI

@MainActor final class BackgroundPictureTests: XCTestCase {
    private func picture(_ attributes: String, _ content: String, limit: CGFloat = 1000) async throws -> Canvas {
        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" \(attributes)>\(content)</svg>".utf8)
        let image = await BackgroundPicture.rasterized(svg, limit: CGSize(width: limit, height: limit))
        return try XCTUnwrap(Canvas(try XCTUnwrap(image, attributes)))
    }

    /// 不透明度、红、绿、蓝各一个字节
    private func pixel(_ canvas: Canvas, _ x: Int, _ y: Int) -> UInt32 {
        canvas.memory.advanced(by: y * canvas.bytesPerRow).assumingMemoryBound(to: UInt32.self)[x]
    }

    /// 左上 300×200 是红的，其余是绿的
    private let corner = "<rect width=\"5000\" height=\"5000\" fill=\"#0f0\"/><rect width=\"300\" height=\"200\" fill=\"#f00\"/>"
    private func corner(of canvas: Canvas) -> [UInt32] { [pixel(canvas, 0, 0), pixel(canvas, 299, 199), pixel(canvas, 300, 199), pixel(canvas, 299, 200)] }
    private let expectedCorner: [UInt32] = [0xFFFF0000, 0xFFFF0000, 0xFF00FF00, 0xFF00FF00]

    func testPictureHasItsOwnSize() async throws {
        for size in [[640, 480], [641, 333]] {
            let canvas = try await picture("width=\"\(size[0])\" height=\"\(size[1])\"", corner)
            XCTAssertEqual([canvas.width, canvas.height], size)
            XCTAssertEqual(corner(of: canvas), expectedCorner)
            XCTAssertEqual(pixel(canvas, size[0] - 1, size[1] - 1), 0xFF00FF00, "\(size)：边上不能露缝")
        }
        let rounded = try await picture("width=\"640.4\" height=\"479.6\"", corner)
        XCTAssertEqual([rounded.width, rounded.height], [640, 480])
    }

    /// 没写尺寸的图，浏览器按 300×150 里放得下的最大尺寸算
    func testPictureWithoutSize() async throws {
        let canvas = try await picture("viewBox=\"0 0 900 600\"", "<rect width=\"900\" height=\"600\" fill=\"#00f\"/>")
        XCTAssertEqual([canvas.width, canvas.height], [225, 150])
        XCTAssertEqual([pixel(canvas, 0, 0), pixel(canvas, 224, 149)], [0xFF0000FF, 0xFF0000FF])
    }

    /// AppKit 自带的那套画不对的写法
    func testCommonFeatures() async throws {
        let half = "width=\"400\" height=\"200\"", centre = (200, 100)
        for (content, attributes, colour) in [
            ("<rect width=\"100%\" height=\"100%\" fill=\"#00f\"/>", half, 0xFF0000FF),
            ("", half + " style=\"background:#00f\"", 0xFF0000FF),
            ("<rect width=\"400\" height=\"200\" fill=\"hsl(240 100% 50%)\"/>", half, 0xFF0000FF),
            ("<rect width=\"400\" height=\"200\" fill=\"#0ff\"/><rect width=\"400\" height=\"200\" fill=\"#f0f\" style=\"mix-blend-mode:multiply\"/>", half, 0xFF0000FF),
            ("<circle cx=\"25%\" cy=\"50%\" r=\"10\" fill=\"#00f\"/>", half, 0)
        ] as [(String, String, UInt32)] {
            let canvas = try await picture(attributes, content)
            XCTAssertEqual(pixel(canvas, centre.0, centre.1), colour, content)
        }
    }

    /// 尺寸是图里写的，多大都有可能：只画得见的左上角
    func testHugePicturesAreCropped() async throws {
        for side in ["20000", "1e6"] {
            let canvas = try await picture("width=\"\(side)\" height=\"\(side)\"", corner)
            XCTAssertEqual([canvas.width, canvas.height], [1000, 1000], side)
            XCTAssertEqual(corner(of: canvas), expectedCorner, side)
        }
        for attributes in ["width=\"1e12\" height=\"1e12\"", "width=\"1e30\" height=\"1e30\"", "viewBox=\"0 0 1e20 1e20\"", "width=\"1e400\" height=\"nan\"", "width=\"0\" height=\"0\""] {
            let image = await BackgroundPicture.rasterized(Data("<svg xmlns=\"http://www.w3.org/2000/svg\" \(attributes)>\(corner)</svg>".utf8), limit: CGSize(width: 1000, height: 1000))
            XCTAssertLessThanOrEqual(image?.width ?? 0, 1000, attributes)
        }
    }

    func testBrokenPictures() async {
        for text in ["", "not a picture", "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"10\"", "<svg width=\"10\" height=\"10\"/>"] {
            let image = await BackgroundPicture.rasterized(Data(text.utf8), limit: CGSize(width: 1000, height: 1000))
            XCTAssertNil(image, text)
        }
    }

    /// 从文件读进来，在主线程回调
    func testLoad() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).SVG")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"50\" height=\"40\"/>".utf8).write(to: url)
        let loaded = expectation(description: "loaded")
        BackgroundPicture.load(url.path) { image in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual([image.width, image.height], [50, 40])
            loaded.fulfill()
        }
        await fulfillment(of: [loaded], timeout: 20)
    }
}
