/// CSS 里的颜色空间，以及用它写颜色时三个分量的规矩
enum CSSColorSpace {
    /// rgb()，分量以 255 为满
    case rgb
    case hsl, hwb
    case lab, lch, oklab, oklch
    case srgb, srgbLinear, displayP3, displayP3Linear, a98RGB, prophotoRGB, rec2020
    case xyzD50, xyzD65

    /// 各自有专门的函数的（`rgb(…)`、`lab(…)`）
    static let functions: [String: CSSColorSpace] = [
        "rgb": .rgb, "rgba": .rgb, "hsl": .hsl, "hsla": .hsl, "hwb": .hwb, "lab": .lab, "lch": .lch, "oklab": .oklab, "oklch": .oklch,
    ]
    /// `color()` 的第一个参数
    static let predefined: [String: CSSColorSpace] = [
        "srgb": .srgb, "srgb-linear": .srgbLinear, "display-p3": .displayP3, "display-p3-linear": .displayP3Linear,
        "a98-rgb": .a98RGB, "prophoto-rgb": .prophotoRGB, "rec2020": .rec2020, "xyz": .xyzD65, "xyz-d50": .xyzD50, "xyz-d65": .xyzD65,
    ]
    /// `color-mix(in …)` 能用的
    static let interpolation = predefined.merging(functions.filter { !["rgb", "rgba", "hsla"].contains($0.key) }) { $1 }

    /// CSS Color 4 之前就有的写法：参与运算后一律对外说成 color(srgb …)，`none` 也只当 0 显示
    var isLegacy: Bool { self == .rgb || self == .hsl || self == .hwb }

    /// 色相是第几个分量
    var hueIndex: Int? {
        switch self {
        case .hsl, .hwb: return 0
        case .lch, .oklch: return 2
        default: return nil
        }
    }

    /// 相对颜色里引用各分量用的名字
    var channelNames: [String] {
        switch self {
        case .hsl: return ["h", "s", "l"]
        case .hwb: return ["h", "w", "b"]
        case .lab, .oklab: return ["l", "a", "b"]
        case .lch, .oklch: return ["l", "c", "h"]
        case .xyzD50, .xyzD65: return ["x", "y", "z"]
        default: return ["r", "g", "b"]
        }
    }

    /// 100% 对应的数（色相不能写百分比，那一格没有意义）
    var percentReferences: [Double] {
        switch self {
        case .rgb: return [255, 255, 255]
        case .hsl, .hwb: return [1, 100, 100]
        case .lab: return [100, 125, 125]
        case .lch: return [100, 150, 1]
        case .oklab: return [1, 0.4, 0.4]
        case .oklch: return [1, 0.4, 1]
        default: return [1, 1, 1]
        }
    }
}
