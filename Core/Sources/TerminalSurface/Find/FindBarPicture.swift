import Basics
import CoreGraphics
import Raster

/// 某一刻查找条的样子
struct FindBarPicture: Equatable {
    let layout: FindBarLayout
    let text: [UInt16]
    let counter: [UInt16]
    /// 选中的那一段，没选中是空的
    let selected: Range<Int>
    /// 输入法正在组的那一段
    let marked: Range<Int>?
    /// 插入点，灭着、没有焦点时是 nil
    let caret: Int?
    /// 拖着的文字会插在哪
    let dropCaret: Int?
    let scroll: Int
    let isActive: Bool

    /// 计数比正文淡一些
    private static let counterOpacity = 0.6

    static func == (a: FindBarPicture, b: FindBarPicture) -> Bool {
        a.layout.bar == b.layout.bar && a.text == b.text && a.counter == b.counter && a.selected == b.selected
            && a.marked == b.marked && a.caret == b.caret && a.dropCaret == b.dropCaret && a.scroll == b.scroll && a.isActive == b.isActive
    }

    var frame: PixelRect { Self.snapped(layout.bar) }

    private static func snapped(_ rect: CGRect) -> PixelRect {
        PixelRect(left: round(rect.minX), top: round(rect.minY), right: round(rect.maxX), bottom: round(rect.maxY))
    }

    private static func round(_ value: Double) -> Int { Int((value + 0.5).rounded(.down)) }

    // MARK: 画

    /// 浮层自成一个合成层：先整个画好，再盖到正文上面
    func paint(on canvas: Canvas, colors: PageColors, selectionColor: RGBA) {
        canvas.withGroup(in: frame, opacity: 1) {
            let box = RoundedBox(frame, radius: layout.radius)
            // 底色往里缩半个边框，不然圆角外缘会透出一圈底色
            box.inset(by: layout.border / 2).fill(on: canvas, colors.background)
            box.stroke(on: canvas, colors.text, width: layout.border)
            canvas.withClip(Self.snapped(layout.input)) { paintField(on: canvas, colors, selectionColor) }
            guard !counter.isEmpty else { return }
            canvas.withGroup(in: frame, opacity: Self.counterOpacity) {
                layout.counterText.paint(on: canvas, x: layout.counter.minX, baseline: layout.baseline, color: colors.text)
            }
        }
    }

    private func paintField(on canvas: Canvas, _ colors: PageColors, _ selectionColor: RGBA) {
        if !selected.isEmpty { canvas.fill(selectedArea, selectionColor) }
        paintText(on: canvas, color: colors.text)
        if let marked, !marked.isEmpty {
            // 粗 1 CSS px，贴着文字的下沿。两头各缩一个设备像素，相邻的几段才分得开
            let left = x(of: marked.lowerBound) + 1, right = x(of: marked.upperBound) - 1
            canvas.fill(DeviceRect(x: left, y: Double(layout.caretTop + layout.caretHeight) - layout.scale, width: right - left, height: layout.scale), colors.text)
        }
        for caret in [caret, dropCaret].compactMap({ $0 }) {
            let place = layout.caret(at: caret)
            canvas.fill(PixelRect(x: Self.round(textLeft + place.left), y: layout.caretTop, width: Int(place.width), height: layout.caretHeight), colors.text)
        }
    }

    func paintText(on canvas: Canvas, color: RGBA) {
        layout.text.paint(on: canvas, x: textLeft, baseline: layout.baseline, color: color)
    }

    /// 选中的部分垫的底色，和输入框一样高
    var selectedArea: PixelRect {
        let box = Self.snapped(layout.input)
        return PixelRect(left: Self.round(x(of: selected.lowerBound)), top: box.y, right: Self.round(x(of: selected.upperBound)), bottom: box.bottom).intersection(box)
    }

    /// 文字从哪里开始
    private var textLeft: Double { layout.input.minX - Double(scroll) }
    private func x(of offset: Int) -> Double { textLeft + layout.text.caretX(offset) * layout.scale }
}
