/// calc() 一类的式子。能算的在解析时就算掉了（`calc(2 * 3px)` 直接成为 6px），
/// 留下来的都是要等字号、视口、百分比基准的部分。
indirect enum CSSMathExpression {
    case literal(Double, CSSUnit)
    /// 相对颜色里，原颜色的一个通道
    case channel(String)
    case operation(CSSMathOperator, [CSSMathExpression], CSSMathType)

    var type: CSSMathType {
        switch self {
        case .literal(_, let unit): return CSSMathType(unit.category)
        case .channel: return CSSMathType(.number)
        case .operation(_, _, let type): return type
        }
    }

    var category: CSSMathCategory { type.category ?? .intermediate }

    func value(in context: CSSMathContext) -> Double {
        switch self {
        case .literal(let value, let unit): return context.resolve(value, unit)
        case .channel(let name): return context.channels[name] ?? 0
        case .operation(let operation, let operands, _): return operation.apply(operands.map { $0.value(in: context) })
        }
    }

    /// 不用上下文就知道的值
    private var absoluteValue: Double? {
        guard case .literal(let value, let unit) = self, unit.isAbsolute else { return nil }
        return value
    }
}

/// 给式子求值时要代入的东西
struct CSSMathContext {
    /// 带单位的数是多少（长度换成设备像素，百分比按基准换算……）；默认是数字本身
    var resolve: (Double, CSSUnit) -> Double = { value, _ in value }
    /// 相对颜色里各通道的值
    var channels: [String: Double] = [:]
}

// 下面这些返回 nil 都表示类型不对、整个式子作废
extension CSSMathExpression {
    // MARK: 四则运算

    static func sum(_ a: CSSMathExpression, _ b: CSSMathExpression, _ operation: CSSMathOperator) -> CSSMathExpression? {
        if case .literal(let x, let unit) = a, case .literal(let y, unit) = b { return .literal(operation.apply([x, y]), unit) }
        guard let type = CSSMathType.sum(a.type, b.type), type.category != nil else { return nil }
        return .operation(operation, [a, b], type)
    }

    static func product(_ a: CSSMathExpression, _ b: CSSMathExpression) -> CSSMathExpression? {
        if case .literal(let x, let unit) = a, case .literal(let y, .number) = b { return .literal(x * y, unit) }
        if case .literal(let x, .number) = a, case .literal(let y, let unit) = b { return .literal(x * y, unit) }
        guard let type = CSSMathType.product(a.type, b.type), type.category != nil else { return nil }
        return .operation(.multiply, [a, b], type)
    }

    static func quotient(_ a: CSSMathExpression, _ b: CSSMathExpression) -> CSSMathExpression? {
        if case .literal(let x, let unit) = a, case .literal(let y, .number) = b { return .literal(x / y, unit) }
        guard let type = CSSMathType.product(a.type, b.type.inverted), type.category != nil else { return nil }
        if case .literal(1, .number) = a { return b.inverted }
        return .operation(.multiply, [a, b.inverted], type)
    }

    private var inverted: CSSMathExpression {
        switch self {
        case .literal(let value, .number) where value != 0: return .literal(1 / value, .number)
        case .operation(.invert, let operands, _): return operands[0]
        default: return .operation(.invert, [self], category == .number ? CSSMathType(.number) : type.inverted)
        }
    }

    // MARK: 函数

    /// calc()、min()、sin()……（clamp() 和 round() 的参数写法特殊，由解析器单独处理）
    static func function(_ name: String, _ x: [CSSMathExpression]) -> CSSMathExpression? {
        switch (name, x.count) {
        case ("calc", 1), ("-webkit-calc", 1): return x[0]
        case ("min", 1...): return comparison(.min, x)
        case ("max", 1...): return comparison(.max, x)
        case ("mod", 2): return comparison(.mod, x)
        case ("rem", 2): return comparison(.rem, x)
        case ("sin", 1): return trigonometric(.sin, x[0])
        case ("cos", 1): return trigonometric(.cos, x[0])
        case ("tan", 1): return trigonometric(.tan, x[0])
        case ("asin", 1): return x[0].category == .number ? make(.asin, x, .angle) : nil
        case ("acos", 1): return x[0].category == .number ? make(.acos, x, .angle) : nil
        case ("atan", 1): return x[0].category == .number ? make(.atan, x, .angle) : nil
        case ("atan2", 2): return x[0].category == x[1].category ? make(.atan2, x, .angle) : nil
        case ("pow", 2): return x.allSatisfy { $0.category == .number } ? make(.pow, x, .number) : nil
        case ("log", 1...2): return x.allSatisfy { $0.category == .number } ? make(.log, x, .number) : nil
        case ("hypot", 1...100): return comparison(.hypot, x)
        case ("sqrt", 1): return exponential(.sqrt, x[0], x[0].category)
        case ("exp", 1): return exponential(.exp, x[0], .number)
        case ("abs", 1): return x[0].category == .intermediate ? nil : make(.abs, x, x[0].category)
        case ("sign", 1): return x[0].category == .intermediate ? nil : make(.sign, x, .number)
        case ("progress", 3): return progress(x)
        default: return nil
        }
    }

    /// 操作数和结果是同一类东西的函数：min / max / clamp / round / mod / rem / hypot
    static func comparison(_ operation: CSSMathOperator, _ x: [CSSMathExpression]) -> CSSMathExpression? {
        // 只有一个参数的 min / max 就是参数本身，这时连 px² 这种中间结果都可以
        if x.count == 1, operation != .hypot { return x[0] }
        guard x[0].category != .intermediate else { return nil }
        var category = x[0].category
        for operand in x.dropFirst() {
            guard let common = CSSMathCategory.common(category, operand.category) else { return nil }
            category = common
        }
        return make(operation, x, category)
    }

    private static func trigonometric(_ operation: CSSMathOperator, _ x: CSSMathExpression) -> CSSMathExpression? {
        switch x.category {
        case .angle: return make(operation, [x], .number)
        case .number: return product(x, .literal(CSSMathOperator.degreesPerRadian, .number)).map { make(operation, [$0], .number) }
        default: return nil
        }
    }

    /// sqrt() 和 exp() 本来只收纯数，但 Blink 只在参数当场能算时才检查，`sqrt(1em)` 会放行
    private static func exponential(_ operation: CSSMathOperator, _ x: CSSMathExpression, _ category: CSSMathCategory) -> CSSMathExpression? {
        if x.category == .intermediate || (x.absoluteValue != nil && x.category != .number) { return nil }
        return make(operation, [x], category)
    }

    private static func progress(_ x: [CSSMathExpression]) -> CSSMathExpression? {
        guard x[0].category != .intermediate, x.allSatisfy({ $0.category == x[0].category }) else { return nil }
        if case .literal(let value, let unit) = x[0], case .literal(let start, unit) = x[1], case .literal(let end, unit) = x[2] {
            let progress = CSSMathOperator.progress.apply([value, start, end])
            return .literal(progress.isNaN ? 1 : progress, .number)     // Blink 在这条路上把 0/0 夹成了 1
        }
        return .operation(.progress, x, CSSMathType(.number))
    }

    private static func make(_ operation: CSSMathOperator, _ x: [CSSMathExpression], _ category: CSSMathCategory) -> CSSMathExpression {
        let values = x.compactMap(\.absoluteValue)
        guard values.count == x.count else { return .operation(operation, x, CSSMathType(category)) }
        return .literal(operation.apply(values), CSSUnit.canonical(for: category))
    }
}
