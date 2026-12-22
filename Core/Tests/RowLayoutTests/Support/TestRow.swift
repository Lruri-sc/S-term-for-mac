import CoreGraphics
import Foundation
import Raster
import RowLayout
import TerminalEngine
import TerminalHost
import TextStack

/// 引擎里的一行，按默认字体排好
struct TestRow {
    static let fonts = FontLibrary(bundledFonts: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../S-term/Resources/Fonts").standardizedFileURL)

    static func typesetter(scale: Double = 2, fontSize: Double = 22) -> RowTypesetter {
        let typesetter = RowTypesetter(fonts: fonts)
        typesetter.configure(fontFamily: "\"Dudu Calligraphy\", \"Faraco Hand\", FZMiaoWu", fontSize: fontSize, lineHeight: CSSLineHeight.parse("1.3")!,
                             viewport: CGSize(width: 800, height: 568), devicePixelRatio: scale)
        return typesetter
    }

    let terminal: Terminal
    let box: RowBox
    var metrics: GridMetrics { box.typesetter.metrics }
    var line: BufferLine? { terminal.buffer.active.getLine(0) }

    init(_ text: String, cols: Int = 40, scale: Double = 2) {
        terminal = Terminal(cols: cols, rows: 4, scrollback: 0)
        terminal.write(text)
        box = RowBox(typesetter: Self.typesetter(scale: scale))
        box.setGeometry(width: 760, alternate: false)
        box.setContent(box.typesetter.builder.content(of: terminal.buffer.active.getLine(0), cols: cols))
    }

    /// 单独画出来的这一行，白底
    func picture(overlay: RowOverlay = RowOverlay()) -> Canvas {
        let scale = box.typesetter.devicePixelRatio
        let canvas = Canvas(width: Int(760 * scale), height: Int((box.height * scale).rounded(.up)))
        canvas.fill(canvas.bounds, .white)
        box.paint(on: canvas, x: 0, y: 0, overlay: overlay, isActive: true, drawsCursor: true)
        return canvas
    }
}

extension Canvas {
    /// 有没有不是白色的像素
    func isBlank(in area: CGRect) -> Bool {
        for y in max(0, Int(area.minY))..<min(height, Int(area.maxY)) {
            let row = memory.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in max(0, Int(area.minX))..<min(width, Int(area.maxX)) where row[x] != 0xFFFF_FFFF { return false }
        }
        return true
    }
}
