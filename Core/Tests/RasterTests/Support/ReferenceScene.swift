import AppKit
import Basics
import CoreText
import ImageIO
import XCTest
@testable import Raster

/// 一张原版截图，加上重画它要走的每一步。
/// 步骤是照着从原版页面量到的几何记下来的，坐标都是设备像素；放在 RasterFixtures 里，和测试目标分开，免得构建时报未处理的资源
struct ReferenceScene: Decodable {
    let width: Int
    let height: Int
    let isMultisampled: Bool?
    /// 用到系统字体时，截图那会儿它的版本
    let systemFont: SystemFont?
    /// 页面背景
    let backdrop: [Step]
    /// 盖在背景上的正文
    let content: [Step]

    struct SystemFont: Decodable {
        let name: String
        let version: String
    }

    /// 只有一项有值
    struct Step: Decodable {
        var fill: Fill?
        var gradient: GradientFill?
        var tile: Tile?
        var text: Text?
        var linesUnderText: Lines?
        var lineThroughText: Lines?
        var clip: Nested?
        var group: Nested?
    }

    struct Fill: Decodable {
        let rect: PixelRect
        let color: RGBA
        let opacity: Double?
    }

    struct GradientFill: Decodable {
        /// 边框盒的位置和大小、背景的偏移和大小，都是 1/64 像素
        let box: [Int32]
        let shape: String
        let stops: [Stop]
        let opacity: Double?

        struct Stop: Decodable {
            let color: RGBA
            let fraction: Double
            let pixels: Double
        }
    }

    struct Tile: Decodable {
        let rect: PixelRect
        let x: Int
        let y: Int
    }

    struct Run: Decodable {
        /// 文件名，或者系统字体的 PostScript 名
        let font: String
        let size: Double
        let bold: Bool?
        let italic: Bool?
        /// 每个字形是 [编号, x] 或 [编号, x, y]
        let glyphs: [[Double]]
    }

    struct Text: Decodable {
        let run: Run
        let x: Double
        let baseline: Int
        let color: RGBA
        let opacity: Double?
    }

    struct Lines: Decodable {
        let decoration: Decoration
        let x: Double
        let baseline: Int
        let width: Double
        let avoiding: [Run]?
        let opacity: Double?

        struct Decoration: Decodable {
            let lines: [String]
            let style: String
            let color: RGBA
            let fontSize: Double
            let ascent: Int
        }
    }

    struct Nested: Decodable {
        let rect: PixelRect
        let opacity: Double?
        let ops: [Step]
    }
}

extension ReferenceScene {
    private static let core = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let fixtures = core.appendingPathComponent("Tests/RasterFixtures")
    private static let fonts = core.deletingLastPathComponent().appendingPathComponent("S-term/Resources/Fonts")

    init(_ name: String) throws {
        self = try JSONDecoder().decode(ReferenceScene.self, from: Data(contentsOf: Self.fixtures.appendingPathComponent(name + ".json")))
    }

    static func image(_ name: String) throws -> Canvas {
        let source = CGImageSourceCreateWithURL(fixtures.appendingPathComponent(name + ".png") as CFURL, nil)
        guard let image = source.flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }), let canvas = Canvas(image) else { throw CocoaError(.fileReadCorruptFile) }
        return canvas
    }

    static func font(_ name: String, size: Double) throws -> CTFont {
        guard name.contains(".") else {
            try XCTSkipIf(NSFont(name: name, size: size) == nil, "没装 \(name)")
            return CTFontCreateWithName(name as CFString, size, nil)
        }
        let descriptors = CTFontManagerCreateFontDescriptorsFromURL(fonts.appendingPathComponent(name) as CFURL) as? [CTFontDescriptor]
        guard let descriptor = descriptors?.first else { throw CocoaError(.fileReadNoSuchFile) }
        return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }

    func render() throws -> Canvas {
        let below = Canvas(width: width, height: height), canvas = Canvas(width: width, height: height)
        let painter = Painter()
        try painter.paint(backdrop, on: below)
        canvas.isMultisampled = isMultisampled
        try canvas.paintLayer(in: canvas.bounds, over: .canvas(below)) { try painter.paint(content, on: canvas) }
        return canvas
    }

    private final class Painter {
        private var faces: [String: FontFace] = [:]

        func paint(_ steps: [Step], on canvas: Canvas) throws {
            for step in steps {
                if let s = step.fill { canvas.fill(s.rect, s.color, opacity: s.opacity ?? 1) }
                if let s = step.gradient { canvas.fill(layer(s.box), with: gradient(s), opacity: s.opacity ?? 1) }
                if let s = step.tile { canvas.tile(try ReferenceScene.image("tile"), originX: s.x, originY: s.y, in: s.rect) }
                if let s = step.text { canvas.draw(try run(s.run), x: s.x, baseline: Double(s.baseline), color: s.color, opacity: s.opacity ?? 1) }
                if let s = step.linesUnderText {
                    canvas.drawLinesUnderText(try decoration(s.decoration), x: s.x, baseline: s.baseline, width: s.width, avoiding: try (s.avoiding ?? []).map(run), opacity: s.opacity ?? 1)
                }
                if let s = step.lineThroughText { canvas.drawLineThroughText(try decoration(s.decoration), x: s.x, baseline: s.baseline, width: s.width, opacity: s.opacity ?? 1) }
                if let s = step.clip { try canvas.withClip(s.rect) { try paint(s.ops, on: canvas) } }
                if let s = step.group { try canvas.withGroup(in: s.rect, opacity: s.opacity ?? 1) { try paint(s.ops, on: canvas) } }
            }
        }

        private func run(_ run: Run) throws -> GlyphRun {
            let (bold, italic) = (run.bold ?? false, run.italic ?? false)
            let key = "\(run.font) \(run.size) \(bold) \(italic)"
            if faces[key] == nil {
                let font = try ReferenceScene.font(run.font, size: run.size)
                faces[key] = FontFace(ctFont: font, pixelSize: run.size, syntheticBold: bold, syntheticItalic: italic,
                                      hasColorGlyphs: CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs))
            }
            return GlyphRun(face: faces[key]!, glyphs: run.glyphs.map { .init(CGGlyph($0[0]), x: $0[1], y: $0.count > 2 ? $0[2] : 0) })
        }

        private func layer(_ box: [Int32]) -> BackgroundLayer {
            let v = box.map { LayoutUnit(raw: $0) }
            return BackgroundLayer(boxX: v[0], boxY: v[1], boxWidth: v[2], boxHeight: v[3], offsetX: v[4], offsetY: v[5], width: v[6], height: v[7])
        }

        private func gradient(_ fill: GradientFill) -> Gradient {
            let shapes: [String: Gradient.Shape] = ["toBottom": .toBottom, "toRight": .toRight, "toTopRight": .toTopRight, "toBottomRight": .toBottomRight, "circle": .circle]
            return Gradient(shapes[fill.shape]!, fill.stops.map { .init($0.color, fraction: $0.fraction, pixels: $0.pixels) })
        }

        private func decoration(_ d: Lines.Decoration) throws -> TextDecoration {
            let lines: [String: TextDecoration.Lines] = ["underline": .underline, "overline": .overline, "lineThrough": .lineThrough]
            let styles: [String: TextDecoration.Style] = ["solid": .solid, "double": .double, "dotted": .dotted, "dashed": .dashed, "wavy": .wavy]
            return TextDecoration(lines: TextDecoration.Lines(d.lines.map { lines[$0]! }), style: styles[d.style]!, color: d.color, fontSize: d.fontSize, ascent: d.ascent)
        }
    }
}

extension PixelRect: Decodable {
    /// [x, y, 宽, 高]
    public init(from decoder: Decoder) throws {
        let v = try [Int](from: decoder)
        self.init(x: v[0], y: v[1], width: v[2], height: v[3])
    }
}

extension RGBA: Decodable {
    /// [r, g, b] 或 [r, g, b, a]
    public init(from decoder: Decoder) throws {
        let v = try [Double](from: decoder)
        self.init(UInt8(v[0]), UInt8(v[1]), UInt8(v[2]), v.count > 3 ? v[3] : 1)
    }
}
