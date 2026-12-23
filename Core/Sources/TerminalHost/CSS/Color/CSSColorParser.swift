/// `<color>` 的文法（CSS Color 4、5）
enum CSSColorParser {
    static func parse(_ components: [CSSComponentValue]) -> CSSColor? {
        var reader = CSSValueReader(components)
        guard let color = color(&reader), reader.isAtEnd else { return nil }
        return color
    }

    /// 不是颜色时原地不动
    private static func color(_ reader: inout CSSValueReader) -> CSSColor? {
        let color: CSSColor?
        switch reader.next {
        case .hash(let digits)?: color = hex(digits)
        case .ident(let name)?: color = CSSColorKeyword.color(CSSSyntax.lowercased(name))
        case .function(let name, let contents)?: color = function(name, contents)
        default: color = nil
        }
        if color != nil { reader.advance() }
        return color
    }

    /// `#rgb`、`#rgba`、`#rrggbb`、`#rrggbbaa`
    private static func hex(_ digits: String) -> CSSColor? {
        var digits = Array(digits.unicodeScalars)
        guard [3, 4, 6, 8].contains(digits.count) else { return nil }
        if digits.count <= 4 { digits = digits.flatMap { [$0, $0] } }
        if digits.count == 6 { digits += ["F", "F"] }
        // 逐个看：UInt32(_:radix:) 连正负号也收
        guard digits.allSatisfy({ $0.properties.isASCIIHexDigit }), let value = UInt32(String(String.UnicodeScalarView(digits)), radix: 16) else { return nil }
        return .absolute(AbsoluteColor(rgb: value >> 8, alpha: value & 0xFF))
    }

    private static func function(_ name: String, _ contents: [CSSComponentValue]) -> CSSColor? {
        var reader = CSSValueReader(contents)
        let result: CSSColor?
        switch name {
        case "color-mix": result = mix(&reader)
        case "alpha": result = relativeAlpha(&reader)
        case "contrast-color": result = color(&reader).map(CSSColor.contrast)
        case "light-dark": result = lightDark(&reader)
        default: result = channels(of: name, &reader)
        }
        return reader.isAtEnd ? result : nil
    }

    /// 网页固定是浅色外观，永远用前一个；后一个只要求写对
    private static func lightDark(_ reader: inout CSSValueReader) -> CSSColor? {
        guard let light = color(&reader), reader.consumeComma(), color(&reader) != nil else { return nil }
        return light
    }

    // MARK: rgb()、hsl()、lab()、color()……

    private enum Channel {
        case none
        case value(CSSMathExpression)

        var expression: CSSMathExpression? {
            if case .value(let expression) = self { return expression } else { return nil }
        }

        /// 写死的数（不是 calc 里剩下的式子）的种类
        var literalCategory: CSSMathCategory? {
            if case .value(.literal(_, let unit)) = self { return unit.category } else { return nil }
        }
    }

    private static func channels(of function: String, _ reader: inout CSSValueReader) -> CSSColor? {
        var origin: CSSColor?
        if reader.consume(keyword: "from") {
            origin = color(&reader)
            if origin == nil { return nil }
        }
        var space = CSSColorSpace.functions[function]
        if function == "color" {
            space = reader.nextKeyword.flatMap { CSSColorSpace.predefined[$0] }
            reader.advance()
        }
        guard let space else { return nil }

        let names = origin == nil ? [] : Set(space.channelNames + ["alpha"])
        var channels: [Channel] = [], commas = 0
        for index in 0..<3 {
            guard let value = channel(&reader, index == space.hueIndex ? [.number, .angle] : [.number, .percent], names) else { return nil }
            channels.append(value)
            if index < 2, reader.consumeComma() { commas += 1 }
        }
        guard commas != 1 else { return nil }
        let isLegacySyntax = commas == 2
        var alpha: Channel?
        if isLegacySyntax ? reader.consumeComma() : reader.consumeSlash() {
            alpha = channel(&reader, [.number, .percent], names)
            if alpha == nil { return nil }
        }

        if let origin {
            if isLegacySyntax { return nil }
            return .relative(origin, space: space, channels: channels.map(\.expression), alpha: (alpha ?? .value(.channel("alpha"))).expression)
        }
        let all = channels + [alpha ?? .value(.literal(1, .number))]
        if isLegacySyntax, !followsLegacyRules(space, all) { return nil }
        return .absolute(AbsoluteColor(
            space, written: zip(channels, space.percentReferences).map { value(of: $0, percentReference: $1) },
            alpha: value(of: all[3], percentReference: 1).map { $0 > 0 ? min($0, 1) : 0 },
            isClamped: true,
            isLegacySyntax: isLegacySyntax && all.allSatisfy { $0.literalCategory != nil }))      // 有式子没算掉的，Chromium 当新写法处理
    }

    /// 逗号写法只有 rgb()、hsl() 有，不能写 `none`；rgb 的三个数要么都是百分比、要么都不是，hsl 的后两个必须是百分比
    private static func followsLegacyRules(_ space: CSSColorSpace, _ channels: [Channel]) -> Bool {
        let categories = channels.map { $0.expression?.category }
        guard !categories.contains(nil) else { return false }
        switch space {
        case .rgb: return categories[0] == categories[1] && categories[1] == categories[2]
        case .hsl: return categories[1] == .percent && categories[2] == .percent
        default: return false
        }
    }

    private static func channel(_ reader: inout CSSValueReader, _ allowed: Set<CSSMathCategory>, _ names: Set<String>) -> Channel? {
        if reader.consume(keyword: "none") { return Channel.none }
        guard let expression = number(reader.next, names), allowed.contains(expression.category) else { return nil }
        reader.advance()
        return .value(expression)
    }

    private static func number(_ token: CSSComponentValue?, _ names: Set<String> = []) -> CSSMathExpression? {
        switch token {
        case .number(let value)?: return .literal(value, .number)
        case .percentage(let value)?: return .literal(value, .percent)
        case .dimension(let value, let name)?: return CSSUnit.named(name).map { .literal(value * $0.scale, $0.unit) }
        case .ident(let name)?:
            let name = CSSSyntax.lowercased(name)
            return names.contains(name) ? .channel(name) : nil
        case .function(let name, let contents)?: return CSSMathParser(channels: names, allowsRelativeLengths: false).parse(function: name, contents)
        default: return nil
        }
    }

    private static func value(of channel: Channel, percentReference: Double) -> Double? {
        guard let expression = channel.expression else { return nil }
        let value = expression.value(in: CSSMathContext())
        return expression.category == .percent ? value / 100 * percentReference : value
    }

    // MARK: alpha()

    private static func relativeAlpha(_ reader: inout CSSValueReader) -> CSSColor? {
        guard reader.consume(keyword: "from"), let origin = color(&reader) else { return nil }
        guard reader.consumeSlash() else { return .alpha(origin, .channel("alpha")) }
        return channel(&reader, [.number, .percent], ["alpha"]).map { .alpha(origin, $0.expression) }
    }

    // MARK: color-mix()

    private static func mix(_ reader: inout CSSValueReader) -> CSSColor? {
        var space = CSSColorSpace.oklab, path = HuePath.shorter
        if reader.consume(keyword: "in") {
            guard let chosen = reader.nextKeyword.flatMap({ CSSColorSpace.interpolation[$0] }) else { return nil }
            space = chosen
            reader.advance()
            if space.hueIndex != nil, let chosen = reader.nextKeyword.flatMap(HuePath.init(rawValue:)) {
                path = chosen
                reader.advance()
                guard reader.consume(keyword: "hue") else { return nil }
            }
            guard reader.consumeComma() else { return nil }
        }
        guard let first = mixItem(&reader), reader.consumeComma(), let second = mixItem(&reader) else { return nil }
        if first.isLiteralZero, second.isLiteralZero { return nil }

        // 只写了一边的，另一边取剩下的；加起来不是 100% 的按比例放缩，不足的部分变成透明
        let firstShare = first.share ?? second.share.map { 1 - $0 } ?? 0.5
        let secondShare = second.share ?? 1 - firstShare
        let total = firstShare + secondShare
        if total == 0 { return .mix(first.color, second.color, space: space, path: path, amount: 0, opacity: 0) }
        return .mix(first.color, second.color, space: space, path: path, amount: firstShare == 0 ? 1 : secondShare / total, opacity: min(total, 1))
    }

    /// 颜色和可省略的百分比，先后不拘。直接写的百分比超出 0…100 算错，calc() 算出来的只是截住
    private static func mixItem(_ reader: inout CSSValueReader) -> (color: CSSColor, share: Double?, isLiteralZero: Bool)? {
        var item = color(&reader)
        var share: Double?, isLiteral = false
        if let expression = number(reader.next), expression.category == .percent {
            if case .percentage? = reader.next { isLiteral = true }
            reader.advance()
            let percentage = expression.value(in: CSSMathContext())
            if isLiteral, !(0...100).contains(percentage) { return nil }
            share = (percentage > 0 ? min(percentage, 100) : 0) / 100
        }
        // 没有百分比就不用再试：读到的还是同一处，层层嵌套时会越试越多，一层翻一倍
        if item == nil, share != nil { item = color(&reader) }
        return item.map { ($0, share, isLiteral && share == 0) }
    }
}
