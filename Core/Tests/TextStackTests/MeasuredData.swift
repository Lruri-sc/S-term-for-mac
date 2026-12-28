import AppKit
import Basics
import CoreText
import Foundation
import XCTest
@testable import TextStack

/// 从原版（Chrome 152，macOS）里量来的数据。`edges` 是每个 UTF-16 单元的 [左, 右]，单位 1/64 设备像素
struct MeasuredData: Decodable {
    struct Case: Decodable {
        let family: String
        let bold: Bool
        let italic: Bool
        let size: Double
        let scale: Double
        /// 文字框的高度，设备像素
        let height: Int
        /// 设备像素
        let letterSpacing: Double?
        let lines: [Line]
    }

    struct Line: Decodable {
        let text: String
        let width: Int
        let edges: [Int]
        /// 画的时候实际用的字体 → 字形个数
        let fonts: [String: Int]
        let isRightToLeft: Bool?
        /// canvas 的 measureText
        let canvasWidth: Double?
    }

    struct Metrics: Decodable {
        let family: String
        let bold: Bool
        let italic: Bool
        let size: Double
        let ascent: Int
        let descent: Int
        let lineSpacing: Int
    }

    /// 自动折行折出来的一行：`text` 的 [start, end)
    struct Fragment: Decodable {
        let family: String
        let size: Double
        let text: String
        let start: Int
        let end: Int
        let trimsEnd: Bool
        let edges: [Int]
    }

    let system: String?
    let language: String?
    let cases: [Case]
    let metrics: [Metrics]
    let fragments: [Fragment]
}

enum Fixtures {
    private static let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    static let fonts = tests.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("S-term/Resources/Fonts")
    static let library = FontLibrary(bundledFonts: fonts, locale: TextLocale("zh-CN"))
    static let userFamilies = "\"Dudu Calligraphy\", \"Faraco Hand\", FZMiaoWu"

    /// 方正喵呜不随 app 带，没装的机器上跳过用得到它的测试
    static func needMiaoWu() throws { try XCTSkipIf(NSFont(name: "FZMWK--GBK1-0", size: 12) == nil, "没装方正喵呜") }

    static func load(_ name: String) throws -> MeasuredData {
        try JSONDecoder().decode(MeasuredData.self, from: Data(contentsOf: tests.appendingPathComponent("TextStackFixtures/\(name).json")))
    }

    static func font(_ families: String = userFamilies, size: Double = 22, scale: Double = 2, bold: Bool = false, italic: Bool = false,
                     letterSpacing: Double = 0) throws -> TextFont {
        try XCTUnwrap(library.stack(families)).font(cssSize: size, scale: scale, bold: bold, italic: italic, letterSpacing: letterSpacing)
    }
}

extension FontFace {
    var name: String { CTFontCopyPostScriptName(ctFont) as String }
}

extension ShapeResult {
    var fontNames: [String] { runs.map(\.face.name) }
    var glyphs: [CGGlyph] { runs.flatMap(\.glyphs) }

    /// 每个 UTF-16 单元的 [左, 右]，和 Range.getBoundingClientRect 的取整一样
    func edges(in text: [UInt16], from x: Int = 0) -> [Int] {
        guard end - start > 1 else { return start == end ? [] : [x, x + Int(snappedWidth.raw)] }
        let starts = caretPositions(in: text, midCluster: .start), ends = caretPositions(in: text, midCluster: .end)
        return (0..<(end - start)).flatMap { i -> [Int] in
            let low = min(starts[i], ends[i + 1]), high = max(starts[i], ends[i + 1])
            let left = Int(LayoutUnit.floor(Double(low)).raw)
            return [x + left, x + (low == high ? left : Int(LayoutUnit.ceil(Double(high)).raw))]
        }
    }
}

/// 只有一个方向的一行文字。制表符要知道前面排到哪儿了，所以单独成段
struct Row {
    private(set) var edges: [Int] = []
    private(set) var width = 0
    private(set) var glyphCounts: [String: Int] = [:]

    init(_ text: String, _ font: TextFont, isRightToLeft: Bool = false) {
        let units = Array(text.utf16)
        var start = 0
        while start < units.count {
            let isTab = units[start] == 9
            let end = units[start...].firstIndex { ($0 == 9) != isTab } ?? units.count
            let piece = isTab ? font.shapeTabs(end - start, at: Float(width) / 64, start: start) : font.shape(units, start, end, isRightToLeft: isRightToLeft)
            edges += piece.edges(in: units, from: width)
            width += Int(piece.snappedWidth.raw)
            for run in piece.runs { glyphCounts[run.face.name, default: 0] += run.glyphs.count }
            start = end
        }
    }
}
