import Basics
import XCTest
@testable import Raster

final class GradientTests: XCTestCase {
    private func layer(_ x: Double, _ width: Double, offset: Double, size: Double) -> BackgroundLayer {
        BackgroundLayer(boxX: LayoutUnit(x), boxY: .zero, boxWidth: LayoutUnit(width), boxHeight: LayoutUnit(8), offsetX: LayoutUnit(offset), offsetY: .zero, width: LayoutUnit(size), height: LayoutUnit(8))
    }

    /// 左上角落在整像素上，右下角保留小数，多余的部分切掉
    func testLayerPosition() {
        XCTAssertEqual(layer(10, 8, offset: 2, size: 4).rect, DeviceRect(x: 12, y: 0, width: 4, height: 8))
        XCTAssertEqual(layer(10, 8, offset: 6, size: 4).rect, DeviceRect(x: 16, y: 0, width: 2, height: 8))
        XCTAssertEqual(layer(10, 8, offset: 2.75, size: 3.5).rect, DeviceRect(x: 13, y: 0, width: 3.5, height: 8))
        let shifted = layer(10, 8, offset: -1.5, size: 4)
        XCTAssertEqual(shifted.rect, DeviceRect(x: 10, y: 0, width: 2.5, height: 8))
        XCTAssertEqual(shifted.phase.x, 1.5)
        XCTAssertTrue(layer(10, 8, offset: 9, size: 4).rect.isEmpty)
    }

    /// 形状一样、颜色不同的渐变共用算好的图案，颜色不能串
    func testPatternIsSharedAcrossColors() {
        let canvas = Canvas(width: 16, height: 8)
        func dot(_ color: RGBA) -> Gradient { Gradient(.circle, [.init(color, fraction: 0), .init(color, fraction: 0.5), .init(.clear, fraction: 0.5)]) }
        canvas.fill(layer(0, 8, offset: 0, size: 8), with: dot(RGBA(255, 0, 0)))
        canvas.fill(layer(8, 8, offset: 0, size: 8), with: dot(RGBA(0, 0, 255)))
        XCTAssertEqual(canvas[4, 4], 0xFFFF_0000)
        XCTAssertEqual(canvas[12, 4], 0xFF00_00FF)
        XCTAssertEqual([canvas[0, 0], canvas[7, 7], canvas[8, 0], canvas[15, 7]], [0, 0, 0, 0])
    }

    /// 只重画一部分时，每个像素和整张画出来的一样
    func testPartialRepaintMatches() {
        let strip = Gradient(.toRight, [.init(RGBA(200, 40, 0), pixels: 0), .init(RGBA(200, 40, 0), pixels: 11), .init(RGBA(0, 90, 60, 0.5), pixels: 11), .init(RGBA(0, 90, 60, 0.5), pixels: 40)])
        let slash = Gradient(.toTopRight, [.init(.clear, fraction: 0.4), .init(.black, fraction: 0.4), .init(.black, fraction: 0.6), .init(.clear, fraction: 0.6)])
        for gradient in [strip, slash] {
            let whole = Canvas(width: 40, height: 8), parts = Canvas(width: 40, height: 8)
            let layer = layer(0, 40, offset: 0, size: 39.5)
            whole.fill(layer, with: gradient)
            for x in stride(from: 0, to: 40, by: 7) {
                parts.withClip(PixelRect(x: x, y: 0, width: 7, height: 8)) { parts.fill(layer, with: gradient) }
            }
            assertSamePixels(parts, whole)
        }
    }
}
