import Basics
import Raster
import RowLayout

/// 贴在右上角的提示：几行字，右边一个叉。样子照着查找条，查找条开着时排在它下面
struct NoticeBox: Equatable {
    /// 排成什么样由这些定死，两个提示框一不一样比它们就行
    struct Content: Equatable {
        let lines: [String]
        /// 上面被占到哪里了，设备像素
        let top: Int
        let viewport: Viewport
        /// 字体每换一次就不同
        let generation: Int
    }

    private typealias Style = FindBarLayout.Style
    private static let verticalPadding = 6.0
    private static let lineHeight = 1.5
    /// 第一行和叉之间至少空出来的
    private static let gap = 16.0

    let content: Content
    let frame: PixelRect
    private let border: Int
    private let radius: Double
    private let texts: [TextLine]
    private let cross: TextLine
    private let left: Int
    private let crossLeft: Double
    private let baselines: [Int]

    static func == (a: NoticeBox, b: NoticeBox) -> Bool { a.content == b.content }

    init(_ content: Content, typesetter: RowTypesetter) {
        self.content = content
        let scale = content.viewport.scale, fontSize = typesetter.metrics.fontSize * Style.fontScale
        func pixels(_ css: Double) -> Int { Int((css * scale).rounded()) }
        func text(_ text: String) -> TextLine { TextLine(Array(text.utf16), typesetter: typesetter, fontSize: fontSize) }
        /// 太长的截断，末尾加省略号
        func fitted(_ line: String, _ width: Double) -> TextLine {
            let line = String(String.UnicodeScalarView(line.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 })), whole = text(line)
            if whole.width <= width { return whole }
            var kept = 0, tooMany = line.count
            while tooMany - kept > 1 {
                let middle = (kept + tooMany) / 2
                if text(line.prefix(middle) + "…").width <= width { kept = middle } else { tooMany = middle }
            }
            return text(line.prefix(kept) + "…")
        }

        border = max(1, pixels(Style.border))
        radius = Style.radius * scale
        let edge = border + pixels(Style.horizontalPadding)
        let room = content.viewport.width - 2 * Style.right - 2 * Double(edge) / scale
        let cross = text("×"), corner = Self.gap + cross.width
        let texts = content.lines.enumerated().map { fitted($1, $0 == 0 ? room - corner : room) }
        let width = pixels(texts.enumerated().map { $1.width + ($0 == 0 ? corner : 0) }.max() ?? 0)
        let pitch = pixels(fontSize * Self.lineHeight), padding = border + pixels(Self.verticalPadding)
        let top = content.top + pixels(Style.top), right = pixels(content.viewport.width) - pixels(Style.right)
        frame = PixelRect(left: right - width - 2 * edge, top: top, right: right, bottom: top + 2 * padding + pitch * texts.count)
        left = frame.x + edge
        crossLeft = Double(frame.right - edge) - cross.width * scale
        baselines = texts.indices.map { index in
            let line = texts[index], spare = Double(pitch) - (line.ascent + line.descent) * scale
            return top + padding + pitch * index + Int((spare / 2 + line.ascent * scale).rounded())
        }
        (self.texts, self.cross) = (texts, cross)
    }

    func paint(on canvas: Canvas, colors: PageColors) {
        canvas.withGroup(in: frame, opacity: 1) {
            let box = RoundedBox(frame, radius: radius), inside = box.inset(by: Double(border) / 2)
            inside.fill(on: canvas, colors.window)             // 底色可能是半透明的，不垫一层会和后面的字混在一起
            inside.fill(on: canvas, colors.background)
            box.stroke(on: canvas, colors.text, width: Double(border))
            for (line, baseline) in zip(texts, baselines) { line.paint(on: canvas, x: Double(left), baseline: baseline, color: colors.text) }
            if let baseline = baselines.first { cross.paint(on: canvas, x: crossLeft, baseline: baseline, color: colors.text) }
        }
    }
}
