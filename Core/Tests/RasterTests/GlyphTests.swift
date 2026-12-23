import Basics
import CoreText
import XCTest
@testable import Raster

final class GlyphTests: XCTestCase {
    private func face(_ size: Double, bold: Bool = false) throws -> FontFace {
        FontFace(ctFont: try ReferenceScene.font("Faraco Hand.ttf", size: size), pixelSize: size, syntheticBold: bold, syntheticItalic: false, hasColorGlyphs: false)
    }

    private func glyphs(_ text: String, _ face: FontFace) -> [CGGlyph] {
        let characters = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        CTFontGetGlyphsForCharacters(face.ctFont, characters, &glyphs, characters.count)
        return glyphs
    }

    private let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"

    func testCacheReturnsSameMaskUntilCleared() throws {
        let cache = GlyphCache(), face = try face(26), a = glyphs("A", face)[0]
        let black = GlyphCache.Context(face: face, color: .black, space: .sRGB), white = GlyphCache.Context(face: face, color: .white, space: .sRGB)
        let first = try XCTUnwrap(cache.mask(a, step: 0, black))
        XCTAssertTrue(first === cache.mask(a, step: 0, black))
        XCTAssertFalse(first === cache.mask(a, step: 1, black))
        XCTAssertFalse(first === cache.mask(a, step: 0, white))
        XCTAssertGreaterThan(cache.byteCount, 0)
        cache.removeAll()
        XCTAssertEqual(cache.byteCount, 0)
        XCTAssertFalse(first === cache.mask(a, step: 0, black))
    }

    func testCacheDropsLeastRecentlyUsed() throws {
        let face = try face(26), all = glyphs(alphabet, face), context = GlyphCache.Context(face: face, color: .black, space: .sRGB)
        let cache = GlyphCache(byteLimit: 8 << 10)
        let kept = try XCTUnwrap(cache.mask(all[0], step: 0, context)), dropped = try XCTUnwrap(cache.mask(all[1], step: 0, context))
        for glyph in all.dropFirst(2) {
            _ = cache.mask(glyph, step: 0, context)
            XCTAssertTrue(kept === cache.mask(all[0], step: 0, context))
            XCTAssertLessThanOrEqual(cache.byteCount, 8 << 10)
        }
        XCTAssertFalse(dropped === cache.mask(all[1], step: 0, context))
    }

    func testSpaceHasNoMask() throws {
        let face = try face(26), context = GlyphCache.Context(face: face, color: .black, space: .sRGB)
        XCTAssertNil(GlyphCache().mask(glyphs(" ", face)[0], step: 0, context))
    }

    /// 同样的轮廓，亮字的掩膜比暗字浓
    func testCoverageDependsOnColor() throws {
        let face = try face(26), g = glyphs("g", face)[0], cache = GlyphCache()
        func ink(_ color: RGBA) throws -> Int {
            let mask = try XCTUnwrap(cache.mask(g, step: 0, .init(face: face, color: color, space: .sRGB)))
            return (0..<mask.width * mask.height).reduce(0) { $0 + Int(mask.bytes.load(fromByteOffset: $1, as: UInt8.self)) }
        }
        XCTAssertGreaterThan(try ink(.white), try ink(.black))
    }

    /// 256 px 起画轮廓：每像素只有 5 种覆盖率
    func testLargeGlyphsAreSampled() throws {
        for bold in [false, true] {
            let face = try face(256, bold: bold), g = glyphs("g", face)[0]
            let mask = try XCTUnwrap(GlyphCache().mask(g, step: 0, .init(face: face, color: .black, space: .sRGB)))
            let values = Set((0..<mask.width * mask.height).map { mask.bytes.load(fromByteOffset: $0, as: UInt8.self) })
            XCTAssertEqual(values, [0, 64, 128, 191, 255])
        }
    }

    /// 三次曲线要切得够细，圆不能画成八边形
    func testCubicCurvesAreRound() {
        for radius in [4.0, 15, 30, 100] {
            let side = Int(radius * 2) + 4
            let circle = OutlinePath(CGPath(ellipseIn: CGRect(x: 2, y: -2 - radius * 2, width: radius * 2, height: radius * 2), transform: nil))
            let area = CoverageScanner.coverage(of: circle, width: side, height: side).reduce(0) { $0 + Double($1) } / 255
            XCTAssertEqual(area, .pi * radius * radius, accuracy: radius * 0.5, "半径 \(radius)")
        }
    }

    func testVisualRectCoversTextBoxAndInk() throws {
        let face = try face(26), j = GlyphRun(face: face, glyphs: [.init(glyphs("j", face)[0], x: 0)]), cache = GlyphCache()
        let box = DeviceRect(x: 40.3, y: 20, width: 9.2, height: 30)
        XCTAssertEqual(cache.visualRect(of: [], x: 40.3, baseline: 40, box: box), PixelRect(left: 40, top: 20, right: 50, bottom: 50))
        // j 的钩往左伸到文字框外面
        XCTAssertLessThan(cache.visualRect(of: [j], x: 40.3, baseline: 40, box: box).x, 40)
    }

    func testGlyphsFarOutsideAreIgnored() throws {
        let face = try face(26), canvas = Canvas(width: 4, height: 4)
        canvas.draw(GlyphRun(face: face, glyphs: [.init(glyphs("A", face)[0], x: 1e300)]), x: 0, baseline: 2, color: .black)
        canvas.draw(GlyphRun(face: face, glyphs: [.init(glyphs("A", face)[0], x: .nan)]), x: 0, baseline: 2, color: .black)
        XCTAssertEqual(canvas[1, 1], 0)
    }
}
