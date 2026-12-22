/// 数值的单位。解析时就能换算的（in、turn、ms……）并成各自的基准单位，
/// 剩下的要等知道了字号、视口、百分比基准才能算。
enum CSSUnit {
    case number, percent
    case pixel
    case fontSize, xHeight, zeroAdvance, ideographAdvance, capHeight, lineHeight
    case rootFontSize, rootXHeight, rootZeroAdvance, rootIdeographAdvance, rootCapHeight, rootLineHeight
    case viewportWidth, viewportHeight, viewportMinimum, viewportMaximum
    case degree, second, hertz, dotsPerPixel

    /// 单位名（已转成小写）对应的基准单位和换算系数
    static func named(_ name: String) -> (unit: CSSUnit, scale: Double)? { table[name] }

    /// 不看上下文就知道是多少，可以在解析时直接算掉
    var isAbsolute: Bool {
        switch self {
        case .number, .pixel, .degree, .second, .hertz, .dotsPerPixel: return true
        default: return false
        }
    }

    var category: CSSMathCategory {
        switch self {
        case .number: return .number
        case .percent: return .percent
        case .degree: return .angle
        case .second: return .time
        case .hertz: return .frequency
        case .dotsPerPixel: return .resolution
        default: return .length
        }
    }

    /// 各类数值算完之后用的单位
    static func canonical(for category: CSSMathCategory) -> CSSUnit {
        switch category {
        case .number, .intermediate: return .number
        case .percent: return .percent
        case .length, .lengthPercentage: return .pixel
        case .angle, .anglePercentage: return .degree
        case .time: return .second
        case .frequency: return .hertz
        case .resolution: return .dotsPerPixel
        }
    }

    private static let table: [String: (unit: CSSUnit, scale: Double)] = {
        var table: [String: (unit: CSSUnit, scale: Double)] = [
            "px": (.pixel, 1), "in": (.pixel, 96), "cm": (.pixel, 96 / 2.54), "mm": (.pixel, 96 / 25.4), "q": (.pixel, 96 / 101.6),
            "pt": (.pixel, 96 / 72.0), "pc": (.pixel, 16),
            "em": (.fontSize, 1), "ex": (.xHeight, 1), "ch": (.zeroAdvance, 1), "ic": (.ideographAdvance, 1), "cap": (.capHeight, 1), "lh": (.lineHeight, 1),
            "rem": (.rootFontSize, 1), "rex": (.rootXHeight, 1), "rch": (.rootZeroAdvance, 1), "ric": (.rootIdeographAdvance, 1),
            "rcap": (.rootCapHeight, 1), "rlh": (.rootLineHeight, 1),
            "deg": (.degree, 1), "grad": (.degree, 360 / 400.0), "rad": (.degree, 180 / .pi), "turn": (.degree, 360),
            "s": (.second, 1), "ms": (.second, 0.001), "hz": (.hertz, 1), "khz": (.hertz, 1000),
            "dppx": (.dotsPerPixel, 1), "x": (.dotsPerPixel, 1), "dpi": (.dotsPerPixel, 1 / 96.0), "dpcm": (.dotsPerPixel, 2.54 / 96),
        ]
        // 桌面窗口的大 / 小 / 动态视口是同一个；外面没有查询容器，cq* 也落到视口上
        for prefix in ["v", "sv", "lv", "dv", "cq"] {
            table[prefix + "w"] = (.viewportWidth, 1)
            table[prefix + "i"] = (.viewportWidth, 1)
            table[prefix + "h"] = (.viewportHeight, 1)
            table[prefix + "b"] = (.viewportHeight, 1)
            table[prefix + "min"] = (.viewportMinimum, 1)
            table[prefix + "max"] = (.viewportMaximum, 1)
        }
        return table
    }()
}
