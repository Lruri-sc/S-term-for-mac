import Basics

public enum CursorShape { case block, underline, bar }

/// 光标的外观（styles.css 的 .cursor + 配置），单位 CSS px
public struct CursorStyle {
    public var width: Double, height: Double, translateY: Double
    public var color: RGBA
    public var shape: CursorShape
    public init(width: Double, height: Double, translateY: Double, color: RGBA, shape: CursorShape) {
        self.width = width; self.height = height; self.translateY = translateY; self.color = color; self.shape = shape
    }

    /// 画出来有多高：下划线光标是固定的一条。配置里 cursorTranslateY 写百分比时按它算，不是按配置的光标高度
    public var boxHeight: Double { shape == .underline ? 3 : height }
}

/// 光标该画在行里的什么位置（原版 cursorSpot 的返回值）
public struct CursorSpot {
    public var x: Double
    public var lineTop: Double
    /// 光标压着的字在行里的位置和文字；没压着字就是 nil
    public var glyph: (position: RowPosition, text: [UInt16])?
    public init(x: Double, lineTop: Double, glyph: (position: RowPosition, text: [UInt16])?) { self.x = x; self.lineTop = lineTop; self.glyph = glyph }
}

/// 摆好了的光标，设备像素，相对行的左上角
struct RowCursor {
    /// 往上挪之前的框
    let box: LayoutRect
    /// translateY 是画的时候才整体平移的，不参与取整：配置里写了百分比、em，上下边就会落在像素中间
    let shift: Double
    let color: RGBA
    /// 压在光标底下的字用背景色再画一遍，不然不透明的光标块会把它整个盖住
    let glyph: Glyph?

    struct Glyph {
        let block: TextBlock
        let x: LayoutUnit
        let y: LayoutUnit
    }

    /// 平移之后的框
    var frame: LayoutRect { box.moved(x: .zero, y: LayoutUnit(shift)) }
}

/// 摆好了的输入法预编辑文字
struct RowPreedit {
    let block: TextBlock
    let frame: LayoutRect
}
