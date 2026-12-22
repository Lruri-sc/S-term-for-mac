/// 一个式子算出来是什么东西
enum CSSMathCategory {
    case number, length, percent, lengthPercentage, angle, anglePercentage, time, frequency, resolution
    /// 只能当中间结果的，如 px²
    case intermediate

    /// 相加、比较：两边得是同类；百分比可以和长度、角度混用。混不到一起时为 nil
    static func common(_ a: CSSMathCategory, _ b: CSSMathCategory) -> CSSMathCategory? {
        if a == .intermediate || b == .intermediate { return nil }
        if a == b { return a }
        let pair: Set = [a, b]
        if pair.isSubset(of: [.length, .percent, .lengthPercentage]) { return .lengthPercentage }
        if pair.isSubset(of: [.angle, .percent, .anglePercentage]) { return .anglePercentage }
        return nil
    }
}

/// 乘除法的量纲：各种单位的幂次（css-values-4 "type of a calculation"），`1px * 2px / 1s` 就是 length² · time⁻¹
struct CSSMathType: Equatable {
    /// percent 必须排在最后，`category` 的推断依赖这个顺序
    private enum Base: Int, CaseIterable { case length, angle, time, frequency, resolution, percent }

    private var powers = [Int](repeating: 0, count: Base.allCases.count)
    /// 百分比已经被当成哪一种单位了
    private var percentHint: Base?

    init(_ category: CSSMathCategory) {
        switch category {
        case .number, .intermediate: break
        case .length: self[.length] = 1
        case .percent: self[.percent] = 1
        case .lengthPercentage: (self[.length], percentHint) = (1, .length)
        case .angle: self[.angle] = 1
        case .anglePercentage: (self[.angle], percentHint) = (1, .angle)
        case .time: self[.time] = 1
        case .frequency: self[.frequency] = 1
        case .resolution: self[.resolution] = 1
        }
    }

    /// 幂次对不上任何一种东西时为 nil
    var category: CSSMathCategory? {
        var base = Base.length, sum = 0
        for candidate in Base.allCases where self[candidate] != 0 {
            if sum == 0 { base = candidate } else if candidate != .percent { return .intermediate }
            sum += self[candidate]
        }
        if sum == 0 { return .number }
        if sum != 1 { return .intermediate }
        if percentHint != nil {
            if self[.length] != 0 { return .lengthPercentage }
            return self[.angle] != 0 ? .anglePercentage : nil
        }
        switch base {
        case .length: return .length
        case .angle: return .angle
        case .time: return .time
        case .frequency: return .frequency
        case .resolution: return .resolution
        case .percent: return .percent
        }
    }

    var inverted: CSSMathType {
        var type = self
        type.powers = powers.map(-)
        return type
    }

    /// 加减：两边必须是同一种量纲；对不上时，看把百分比当成某一种单位之后能不能对上
    static func sum(_ a: CSSMathType, _ b: CSSMathType) -> CSSMathType? {
        guard let (a, b) = sharingHint(a, b) else { return nil }
        if a == b { return a }
        for base in Base.allCases where base != .percent {
            let (a, b) = (a.treatingPercent(as: base), b.treatingPercent(as: base))
            if a == b { return a }
        }
        return nil
    }

    static func product(_ a: CSSMathType, _ b: CSSMathType) -> CSSMathType? {
        guard let (a, b) = sharingHint(a, b) else { return nil }
        var product = a
        for base in Base.allCases { product[base] += b[base] }
        return product
    }

    private static func sharingHint(_ a: CSSMathType, _ b: CSSMathType) -> (CSSMathType, CSSMathType)? {
        if let x = a.percentHint, let y = b.percentHint, x != y { return nil }
        guard let hint = a.percentHint ?? b.percentHint else { return (a, b) }
        return (a.treatingPercent(as: hint), b.treatingPercent(as: hint))
    }

    private func treatingPercent(as base: Base) -> CSSMathType {
        guard percentHint == nil else { return self }
        var type = self
        type.percentHint = base
        type[base] += self[.percent]
        type[.percent] = 0
        return type
    }

    private subscript(base: Base) -> Int {
        get { powers[base.rawValue] }
        set { powers[base.rawValue] = newValue }
    }
}
