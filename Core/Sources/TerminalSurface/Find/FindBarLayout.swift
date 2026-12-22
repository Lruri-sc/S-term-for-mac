import Basics
import CoreGraphics
import RowLayout
import TerminalHost

/// 查找条各部分在哪。右上角的小浮层：左边一个输入框，右边是计数，样式跟着终端的字体走。
///
/// 对应原版 buildFindBar 里的那几段样式；长度都是设备像素，照浏览器那样截到 1/64。
struct FindBarLayout {
    /// 样式里写死的几个数，CSS px
    private enum Style {
        static let top = 8.0, right = 12.0
        static let border = 1.0, verticalPadding = 2.0, horizontalPadding = 10.0, gap = 10.0
        static let radius = 4.0
        /// 相对终端字号
        static let fontScale = 0.8
        /// 输入框宽几个字号（12em）
        static let inputWidth = 12.0
        static let lineHeight = CSSLineHeight.parse("1.6")
    }

    let scale: Double
    let bar: CGRect
    /// 输入框。文字竖直方向占满它，横向从它左边起
    let input: CGRect
    /// 计数。没有字的时候宽高都是 0
    let counter: CGRect
    let border: Double
    let radius: Double

    let text: TextLine
    let counterText: TextLine
    let baseline: Int
    /// 插入点画多高：文字的上沿到下沿
    let caretTop: Int
    let caretHeight: Int

    init(text: [UInt16], counter: [UInt16], typesetter: RowTypesetter, viewport: Viewport) {
        let scale = viewport.scale, fontSize = typesetter.metrics.fontSize * Style.fontScale
        self.text = TextLine(text, typesetter: typesetter, fontSize: fontSize)
        counterText = TextLine(counter, typesetter: typesetter, fontSize: fontSize)
        self.scale = scale

        func length(_ css: Double) -> LayoutUnit { LayoutUnit(Double(Float(css * scale))) }
        var context = typesetter.lengthContext
        context.fontSize = Double(Float(fontSize * scale))
        let lineHeight = Style.lineHeight?.devicePixels(in: context) ?? length(fontSize)
        let inputWidth = length(Style.inputWidth * fontSize), counterWidth = counter.isEmpty ? LayoutUnit.zero : length(counterText.width)
        let border = LayoutUnit(max(1, Int(scale * Style.border)))
        let edge = border + length(Style.horizontalPadding), gap = length(Style.gap)
        let width = edge + inputWidth + gap + counterWidth + edge
        let top = length(Style.top), left = length(viewport.width) - length(Style.right) - width
        let contentTop = top + border + length(Style.verticalPadding)

        func rect(_ x: LayoutUnit, _ y: LayoutUnit, _ width: LayoutUnit, _ height: LayoutUnit) -> CGRect {
            CGRect(x: x.double, y: y.double, width: width.double, height: height.double)
        }
        bar = rect(left, top, width, border + length(Style.verticalPadding) + lineHeight + length(Style.verticalPadding) + border)
        input = rect(left + edge, contentTop, inputWidth, lineHeight)
        let counterLeft = left + edge + inputWidth + gap
        self.counter = counter.isEmpty ? rect(counterLeft, contentTop + LayoutUnit(raw: lineHeight.raw / 2), .zero, .zero)
                                       : rect(counterLeft, contentTop, counterWidth, lineHeight)
        self.border = border.double
        radius = length(Style.radius).double

        let ascent = Int((self.text.ascent * scale).rounded()), descent = Int((self.text.descent * scale).rounded())
        let leading = LayoutUnit(raw: (lineHeight - LayoutUnit(ascent + descent)).raw / 2), textTop = contentTop.roundInt + leading.floorInt
        // 空着的时候没有文字可以对齐，浏览器自己算居中，取整的办法不一样，可能低一个设备像素
        caretTop = text.isEmpty ? (contentTop + leading).roundInt : textTop
        caretHeight = ascent + descent
        baseline = textTop + ascent
    }

    func css(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX / scale, y: rect.minY / scale, width: rect.width / scale, height: rect.height / scale) }

    // MARK: 输入框里的文字，横坐标从文字开头算起

    var textWidth: Double { text.width * scale }

    /// 插入点占的那一条，宽 1 CSS px。骑在两个字的交界上，对齐到整像素，不伸出文字和框的范围
    func caret(at offset: Int) -> (left: Double, width: Double) {
        let limit = (max(input.width, textWidth) - scale).rounded(.down)
        let left = min(max(text.caretX(offset) * scale - scale / 2, 0), limit)
        return ((left + 0.5).rounded(.down), scale)
    }

    func offset(atX x: Double) -> Int { text.offset(atX: x / scale) }

    // MARK: 横向滚动。文字比框宽的时候，插入点要保持看得见

    var maximumScroll: Int { max(0, Int(textWidth.rounded()) - Int(input.width.rounded())) }

    /// 要滚到哪里才看得见第 offset 个字之前的插入点。只露出一部分的挪到刚好露全；完全看不见的看 `centersHidden`：放到中间，还是也贴边
    func scroll(revealing offset: Int, from current: Int, centersHidden: Bool) -> Int {
        // 浏览器拿的是插入点在窗口里占到的整像素，所以零头跟输入框停在哪里有关
        let caret = caret(at: offset), origin = input.minX - Double(current)
        let left = (origin + caret.left).rounded(.down) - origin, right = (origin + caret.left + caret.width).rounded(.up) - origin
        let start = Double(current), end = start + input.width
        let target: Double
        if left >= start, right <= end {
            target = start
        } else if centersHidden, right <= start || left >= end {
            target = (left + right - input.width) / 2
        } else {
            target = right > end ? right - input.width : left
        }
        return max(0, min(maximumScroll, Int(target.rounded())))
    }
}
