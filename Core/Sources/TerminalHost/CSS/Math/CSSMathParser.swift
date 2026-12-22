/// 数学函数的解析（css-values-4 的 `<calc-sum>` 文法）
struct CSSMathParser {
    /// 相对颜色里可以引用的通道名
    var channels: Set<String> = []
    /// 收不收 em、vw 这类要看环境的长度
    var allowsRelativeLengths = true

    /// 式子最多嵌套多少层，超过就算写错（和 Blink 的上限相同）
    private static let maximumDepth = 100

    /// `name` 不是数学函数，或者里面写得不对时为 nil
    func parse(function name: String, _ contents: [CSSComponentValue]) -> CSSMathExpression? {
        function(name, contents, depth: 0)
    }

    // MARK: 函数

    private func function(_ name: String, _ contents: [CSSComponentValue], depth: Int) -> CSSMathExpression? {
        var reader = CSSValueReader(contents)
        switch name {
        case "clamp": return clamp(&reader, depth: depth)
        case "round": return round(&reader, depth: depth)
        default: return arguments(&reader, depth: depth).flatMap { CSSMathExpression.function(name, $0) }
        }
    }

    private func arguments(_ reader: inout CSSValueReader, depth: Int) -> [CSSMathExpression]? {
        var list: [CSSMathExpression] = []
        repeat {
            guard let value = sum(&reader, depth: depth) else { return nil }
            list.append(value)
        } while reader.consumeComma()
        return reader.isAtEnd ? list : nil
    }

    /// 上下限可以写 `none`，表示那一侧不设限
    private func clamp(_ reader: inout CSSValueReader, depth: Int) -> CSSMathExpression? {
        let hasMinimum = !reader.consume(keyword: "none")
        let minimum = hasMinimum ? sum(&reader, depth: depth) : nil
        guard hasMinimum == (minimum != nil), reader.consumeComma(),
              let value = sum(&reader, depth: depth), reader.consumeComma() else { return nil }
        let hasMaximum = !reader.consume(keyword: "none")
        let maximum = hasMaximum ? sum(&reader, depth: depth) : nil
        guard hasMaximum == (maximum != nil), reader.isAtEnd else { return nil }

        switch (minimum, maximum) {
        case (let minimum?, let maximum?): return CSSMathExpression.comparison(.clamp, [minimum, value, maximum])
        case (let minimum?, nil): return CSSMathExpression.comparison(.max, [minimum, value])
        case (nil, let maximum?): return CSSMathExpression.comparison(.min, [value, maximum])
        case (nil, nil): return value
        }
    }

    private func round(_ reader: inout CSSValueReader, depth: Int) -> CSSMathExpression? {
        let strategies: [String: CSSMathOperator] = ["nearest": .roundNearest, "up": .roundUp, "down": .roundDown, "to-zero": .roundToZero]
        let strategy = reader.nextKeyword.flatMap { strategies[$0] }
        if strategy != nil {
            reader.advance()
            guard reader.consumeComma() else { return nil }
        }
        guard var operands = arguments(&reader, depth: depth), operands.count <= 2 else { return nil }
        if operands.count == 1 {
            // 省掉步长只对纯数有意义
            guard operands[0].category == .number else { return nil }
            operands.append(.literal(1, .number))
        }
        return CSSMathExpression.comparison(strategy ?? .roundNearest, operands)
    }

    // MARK: 加减乘除

    private func sum(_ reader: inout CSSValueReader, depth outerDepth: Int) -> CSSMathExpression? {
        let depth = outerDepth + 1
        guard depth <= CSSMathParser.maximumDepth, var result = product(&reader, depth: depth) else { return nil }
        var treeDepth = depth + 1
        while case .delimiter(let sign)? = reader.next, sign == "+" || sign == "-" {
            // 加减号两边都要有空白，否则分不清是运算还是正负号
            guard reader.followsWhitespace else { return nil }
            reader.advance()
            guard reader.followsWhitespace, let operand = product(&reader, depth: depth),
                  let next = CSSMathExpression.sum(result, operand, sign == "+" ? .add : .subtract),
                  let deeper = self.depth(of: next, after: treeDepth, base: depth) else { return nil }
            (result, treeDepth) = (next, deeper)
        }
        return result
    }

    private func product(_ reader: inout CSSValueReader, depth: Int) -> CSSMathExpression? {
        guard var result = term(&reader, depth: depth) else { return nil }
        var treeDepth = depth + 1
        while case .delimiter(let sign)? = reader.next, sign == "*" || sign == "/" {
            reader.advance()
            guard let operand = term(&reader, depth: depth),
                  let next = sign == "*" ? CSSMathExpression.product(result, operand) : CSSMathExpression.quotient(result, operand),
                  let deeper = self.depth(of: next, after: treeDepth, base: depth) else { return nil }
            (result, treeDepth) = (next, deeper)
        }
        return result
    }

    /// 平铺的一长串运算（a + b + c……）也会叠出同样深的树，和括号嵌套共用一个上限；算成了常数就不算深
    private func depth(of result: CSSMathExpression, after treeDepth: Int, base: Int) -> Int? {
        guard case .operation = result else { return base + 1 }
        return treeDepth < CSSMathParser.maximumDepth ? treeDepth + 1 : nil
    }

    private func term(_ reader: inout CSSValueReader, depth: Int) -> CSSMathExpression? {
        guard let token = reader.next else { return nil }
        reader.advance()
        switch token {
        case .number(let value): return .literal(value, .number)
        case .percentage(let value): return .literal(value, .percent)
        case .dimension(let value, let name):
            guard let (unit, scale) = CSSUnit.named(name), allowsRelativeLengths || unit.isAbsolute else { return nil }
            return .literal(value * scale, unit)
        case .ident(let name): return constant(CSSSyntax.lowercased(name))
        case .parentheses(let contents):
            var inner = CSSValueReader(contents)
            guard let value = sum(&inner, depth: depth), inner.isAtEnd else { return nil }
            return value
        case .function(let name, let contents): return function(name, contents, depth: depth)
        default: return nil
        }
    }

    private func constant(_ name: String) -> CSSMathExpression? {
        switch name {
        case "infinity": return .literal(.infinity, .number)
        case "-infinity": return .literal(-.infinity, .number)
        case "nan": return .literal(.nan, .number)
        case "pi": return .literal(.pi, .number)
        case "e": return .literal(2.718281828459045, .number)
        default: return channels.contains(name) ? .channel(name) : nil
        }
    }
}
