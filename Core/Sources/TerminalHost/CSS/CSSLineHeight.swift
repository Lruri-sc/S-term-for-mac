import Basics

/// `line-height` 的值：字号的倍数、百分比或长度
public struct CSSLineHeight {
    private enum Value {
        case multiple(Double)
        case percentage(Double)
        case length(CSSLength)
    }

    private let value: Value

    /// 写得不对时为 nil。配置那一层只放行以正数开头的写法，所以这里不管 `normal` 和 calc()
    public static func parse(_ text: String) -> CSSLineHeight? {
        guard let components = CSSSyntax.components(of: text) else { return nil }
        var reader = CSSValueReader(components)
        guard let token = reader.next else { return nil }
        reader.advance()
        guard reader.isAtEnd else { return nil }
        switch token {
        case .number(let multiple) where multiple >= 0: return CSSLineHeight(value: .multiple(multiple))
        case .percentage(let percentage) where percentage >= 0: return CSSLineHeight(value: .percentage(percentage))
        case .dimension: return CSSLength.parse(components, allowsNegative: false).map { CSSLineHeight(value: .length($0)) }
        default: return nil
        }
    }

    /// 一行文字的行盒有多高，设备像素。取整方式随写法不同：`1.3` 截断，`130%` 和 `30px` 四舍五入
    public func devicePixels(in context: CSSLengthContext) -> LayoutUnit {
        switch value {
        case .multiple(let multiple):
            return LayoutUnit(Double(Float(LayoutUnit.round(context.fontSize).double) * Float(multiple * 100) / 100))
        case .percentage(let percentage):
            return LayoutUnit.round(Double(Float(context.fontSize * percentage.rounded(.towardZero) / 100)))
        case .length(let length):
            var context = context
            context.lineHeight = CSSLengthContext.Root.lineHeight * context.devicePixelRatio    // 自己还没定，lh 指上一层的
            return LayoutUnit.round(length.devicePixels(in: context, percentBase: 0))
        }
    }
}
