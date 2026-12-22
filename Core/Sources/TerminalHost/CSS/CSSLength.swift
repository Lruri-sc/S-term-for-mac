import Basics

/// 把相对单位换算成像素要用到的东西。字体量都是终端自己的字体，单位是设备像素。
public struct CSSLengthContext {
    public var devicePixelRatio: Double
    /// 网页视口（窗口内容区），CSS px
    public var viewportWidth: Double
    public var viewportHeight: Double
    /// em
    public var fontSize: Double
    /// ex
    public var xHeight: Double
    /// ch："0" 的前进宽度
    public var zeroAdvance: Double
    /// ic："水" 的前进宽度
    public var ideographAdvance: Double
    /// cap：大写字母高
    public var capHeight: Double
    /// lh：终端的行高（不含为了对齐像素加的补偿）
    public var lineHeight: Double

    /// 除字号以外的字体量先按 CSS 规定的估计值填，有实测值再覆盖
    public init(devicePixelRatio: Double, viewportWidth: Double, viewportHeight: Double, fontSize: Double) {
        self.devicePixelRatio = devicePixelRatio
        self.viewportWidth = viewportWidth
        self.viewportHeight = viewportHeight
        self.fontSize = fontSize
        xHeight = fontSize / 2
        zeroAdvance = fontSize / 2
        ideographAdvance = fontSize
        capHeight = fontSize
        lineHeight = fontSize
    }

    /// 根元素用的是浏览器默认字体和字号，配置改不到它，所以 rem 这一组是定值（CSS px，在原版里实测的）
    enum Root {
        static let fontSize = 16.0
        static let xHeight = 8.272000312805176
        static let zeroAdvance = 9.600000381469727
        static let ideographAdvance = 16.0
        static let capHeight = 13.760000228881836
        static let lineHeight = 22.5
    }

    /// 带单位的数合多少设备像素；`percentBase` 是 100% 对应的设备像素
    func devicePixels(_ value: Double, _ unit: CSSUnit, percentBase: Double) -> Double {
        switch unit {
        case .percent: return Double(Float(value) / 100 * Float(percentBase))
        case .pixel: return value * devicePixelRatio
        case .fontSize: return value * fontSize
        case .xHeight: return value * xHeight
        case .zeroAdvance: return value * zeroAdvance
        case .ideographAdvance: return value * ideographAdvance
        case .capHeight: return value * capHeight
        case .lineHeight: return value * lineHeight
        case .rootFontSize: return value * Root.fontSize * devicePixelRatio
        case .rootXHeight: return value * Root.xHeight * devicePixelRatio
        case .rootZeroAdvance: return value * Root.zeroAdvance * devicePixelRatio
        case .rootIdeographAdvance: return value * Root.ideographAdvance * devicePixelRatio
        case .rootCapHeight: return value * Root.capHeight * devicePixelRatio
        case .rootLineHeight: return value * Root.lineHeight * devicePixelRatio
        case .viewportWidth: return value * viewportWidth / 100 * devicePixelRatio
        case .viewportHeight: return value * viewportHeight / 100 * devicePixelRatio
        case .viewportMinimum: return value * min(viewportWidth, viewportHeight) / 100 * devicePixelRatio
        case .viewportMaximum: return value * max(viewportWidth, viewportHeight) / 100 * devicePixelRatio
        case .number, .degree, .second, .hertz, .dotsPerPixel: return value
        }
    }
}

/// 一个长度或百分比（CSS `<length-percentage>`），可以是 calc() 这样的式子
public struct CSSLength {
    private let expression: CSSMathExpression
    private let allowsNegative: Bool

    /// 写得不对时为 nil。`allowsNegative` 为 false 时，直接写负数算错，式子算出负数按 0
    public static func parse(_ text: String, allowsNegative: Bool = false) -> CSSLength? {
        guard let components = CSSSyntax.components(of: text) else { return nil }
        return parse(components, allowsNegative: allowsNegative)
    }

    public init(pixels: Double) {
        self.init(expression: .literal(pixels, .pixel), allowsNegative: pixels < 0)
    }

    static func parse(_ components: [CSSComponentValue], allowsNegative: Bool) -> CSSLength? {
        var reader = CSSValueReader(components)
        guard let token = reader.next else { return nil }
        reader.advance()
        guard reader.isAtEnd, let expression = expression(token, allowsNegative: allowsNegative) else { return nil }
        return CSSLength(expression: expression, allowsNegative: allowsNegative)
    }

    private init(expression: CSSMathExpression, allowsNegative: Bool) {
        self.expression = expression
        self.allowsNegative = allowsNegative
    }

    private static func expression(_ token: CSSComponentValue, allowsNegative: Bool) -> CSSMathExpression? {
        switch token {
        case .number(0): return .literal(0, .pixel)         // 只有 0 可以不带单位
        case .percentage(let value) where value >= 0 || allowsNegative: return .literal(value, .percent)
        case .dimension(let value, let name) where value >= 0 || allowsNegative:
            guard let (unit, scale) = CSSUnit.named(name), unit.category == .length else { return nil }
            return .literal(value * scale, unit)
        case .function(let name, let contents):
            guard let expression = CSSMathParser().parse(function: name, contents),
                  [.length, .percent, .lengthPercentage].contains(expression.category) else { return nil }
            return expression
        default: return nil
        }
    }

    /// 合多少设备像素。`percentBase`：100% 对应的设备像素（宽度和高度是所在的那一行，位移是光标块自己的高）
    public func devicePixels(in context: CSSLengthContext, percentBase: Double) -> Double {
        // 纯百分比先求出百分数再乘基准，混着长度的逐项换算；单精度下先后不同，会影响截断到哪个 1/64
        let isPercentage = expression.category == .percent
        var value = expression.value(in: CSSMathContext(resolve: { number, unit in
            unit == .percent && isPercentage ? number : context.devicePixels(number, unit, percentBase: percentBase)
        }))
        if isPercentage { value = Double(Float(percentBase) * Float(value) / 100) }
        let limit = 33_554_429.0                            // Blink 给长度设的上限（LayoutUnit 装不下更大的）
        let clamped = value.isNaN ? 0 : max(allowsNegative ? -limit : 0, min(limit, value))
        return Double(Float(clamped))
    }
}
