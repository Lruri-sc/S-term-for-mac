import Basics
import CoreText
import XCTest
@testable import Raster

final class TextDecorationTests: XCTestCase {
    /// 有墨的行
    private func inkedRows(_ canvas: Canvas) -> [Int] {
        (0..<canvas.height).filter { y in (0..<canvas.width).contains { canvas[$0, y] != 0 } }
    }

    private func inkedColumns(_ canvas: Canvas) -> [Int] {
        (0..<canvas.width).filter { x in (0..<canvas.height).contains { canvas[x, $0] != 0 } }
    }

    private func decoration(_ lines: TextDecoration.Lines, _ style: TextDecoration.Style = .solid) -> TextDecoration {
        TextDecoration(lines: lines, style: style, color: .black, fontSize: 20, ascent: 16)
    }

    func testLinePositions() {
        func rows(_ lines: TextDecoration.Lines, _ style: TextDecoration.Style = .solid) -> [Int] {
            let canvas = Canvas(width: 60, height: 60)
            canvas.drawLinesUnderText(decoration(lines, style), x: 5, baseline: 30, width: 50, avoiding: [])
            canvas.drawLineThroughText(decoration(lines, style), x: 5, baseline: 30, width: 50)
            return inkedRows(canvas)
        }
        // 文字框顶在 14，线粗 2
        XCTAssertEqual(rows(.underline), [31, 32])
        XCTAssertEqual(rows(.overline), [12, 13])
        XCTAssertEqual(rows(.lineThrough), [24, 25])
        XCTAssertEqual(rows(.underline, .double), [31, 32, 34, 35])
        XCTAssertEqual(rows(.overline, .double), [9, 10, 12, 13])
    }

    func testUnderlineSkipsDescenders() throws {
        let font = try ReferenceScene.font("Faraco Hand.ttf", size: 20)
        let face = FontFace(ctFont: font, pixelSize: 20, syntheticBold: false, syntheticItalic: false, hasColorGlyphs: false)
        var character: UniChar = 0x67, glyph = CGGlyph(0)
        CTFontGetGlyphsForCharacters(font, &character, &glyph, 1)
        let run = GlyphRun(face: face, glyphs: [.init(glyph, x: 20)])
        let canvas = Canvas(width: 60, height: 60)
        canvas.drawLinesUnderText(decoration(.underline), x: 5, baseline: 30, width: 50, avoiding: [run])
        let columns = inkedColumns(canvas)
        XCTAssertEqual(columns.first, 5)
        XCTAssertEqual(columns.last, 54)
        // 只断开一处，就在 g 的尾巴附近，两边各让出一个线宽
        let gap = (5..<55).filter { !columns.contains($0) }
        let ink = canvas.glyphs.visualRect(of: [run], x: 5, baseline: 30, box: DeviceRect(x: 30, y: 30, width: 0, height: 0))
        XCTAssertFalse(gap.isEmpty)
        XCTAssertEqual(gap, Array((gap.first ?? 0)..<(gap.last ?? -1) + 1))
        XCTAssertGreaterThanOrEqual(gap.first ?? 0, ink.x - 3)
        XCTAssertLessThan(gap.last ?? 0, ink.right + 3)
    }

    func testCharactersThatDoNotInterruptLines() {
        for c in "gjpqyQ,;é" { XCTAssertTrue(TextDecoration.skipsInk(of: c.unicodeScalars.first!.value), "\(c)") }
        for c in "_/\\中かカ한😀⚡│" where c != "│" { XCTAssertFalse(TextDecoration.skipsInk(of: c.unicodeScalars.first!.value), "\(c)") }
    }

    /// 短得放不下两划的虚线就是一条实心的线
    func testShortDashedLineIsSolid() {
        let canvas = Canvas(width: 30, height: 60)
        canvas.drawLinesUnderText(decoration(.underline, .dashed), x: 5, baseline: 30, width: 12, avoiding: [])
        XCTAssertEqual(inkedColumns(canvas), Array(5..<17))
        let long = Canvas(width: 60, height: 60)
        long.drawLinesUnderText(decoration(.underline, .dashed), x: 5, baseline: 30, width: 50, avoiding: [])
        XCTAssertLessThan(inkedColumns(long).count, 50)
    }
}
