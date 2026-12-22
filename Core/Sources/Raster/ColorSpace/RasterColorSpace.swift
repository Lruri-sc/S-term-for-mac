import Basics
import Foundation

/// 画布存的数值属于哪个色彩空间。
///
/// 原版浏览器内核直接在显示器自己的色彩空间里栅格化：颜色先换过去，再做抗锯齿和半透明混合。
/// 黑白文字两种做法没有区别，彩色文字的边缘会差几级到十几级，所以这里也在显示器的空间里画。
public struct RasterColorSpace: Hashable {
    /// 一律不换算，画布里就是 sRGB
    public static let sRGB = RasterColorSpace(.sRGB)!

    private let fromXYZ: Matrix3
    private let encode: TransferFunction
    /// 画布就是 sRGB 时没有
    private let fromSRGB: ColorConversion?

    public var isSRGB: Bool { fromSRGB == nil }

    /// 从显示器的 ICC 描述文件来。不是"三原色矩阵 + 曲线"这一类、或者白点不对的，当 sRGB 处理。
    public init(iccProfile data: Data) {
        self = ICCProfile(data).flatMap(RasterColorSpace.init) ?? .sRGB
    }

    private init?(_ profile: ICCProfile) {
        // 普通 sRGB 屏幕：描述文件里的取整误差不算数，一律不换算
        let profile = profile.isCloseToSRGB ? .sRGB : profile
        guard let fromXYZ = profile.toXYZ.inverted(), let encode = profile.decode.inverted() else { return nil }
        (self.fromXYZ, self.encode) = (fromXYZ, encode)
        fromSRGB = profile.isCloseToSRGB ? nil : ColorConversion(decode: ICCProfile.sRGB.decode, gamut: fromXYZ * ICCProfile.sRGB.toXYZ, encode: encode)
    }

    /// 从图片自己的色彩空间换到画布；不用换时没有
    func conversion(from source: ICCProfile) -> ColorConversion? {
        source.isCloseToSRGB ? fromSRGB : ColorConversion(decode: source.decode, gamut: fromXYZ * source.toXYZ, encode: encode)
    }

    /// 三个分量都是 0...255。画布只有 8 位，超出显示器范围的颜色截到边上
    func convert(_ color: RGBA) -> SIMD3<Double> {
        let encoded = SIMD3(Double(color.r), Double(color.g), Double(color.b))
        guard let fromSRGB else { return encoded }
        return (SIMD3<Double>(fromSRGB(SIMD3<Float>(encoded / 255))) * 255).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255))
    }

    /// 预乘的 B、G、R、A，0...255
    func convert(premultiplied color: SIMD4<Float>) -> SIMD4<Float> { fromSRGB?(premultiplied: color) ?? color }

    /// 预乘的 BGRA8 像素，就地换算
    func convert(_ pixels: UnsafeMutablePointer<UInt32>, _ count: Int) { fromSRGB?(pixels, count) }
}

/// 解码成线性光，换三原色，再编码
struct ColorConversion: Hashable {
    let decode: TransferFunction, gamut: Matrix3, encode: TransferFunction

    func callAsFunction(_ color: SIMD3<Float>) -> SIMD3<Float> {
        let mapped = gamut.applied(to: SIMD3(decode(color.x), decode(color.y), decode(color.z)))
        return SIMD3(encode(mapped.x), encode(mapped.y), encode(mapped.z))
    }

    /// 预乘的 B、G、R、A，0...255
    func callAsFunction(premultiplied color: SIMD4<Float>) -> SIMD4<Float> {
        guard color.w > 0 else { return .zero }
        let rgb = self(SIMD3(color.z, color.y, color.x) / color.w) * color.w
        return SIMD4(rgb.z, rgb.y, rgb.x, color.w).clamped(lowerBound: .zero, upperBound: SIMD4(repeating: color.w))
    }

    /// 预乘的 BGRA8 像素，就地换算。相邻像素常常同色，记住上一个能省掉大半
    func callAsFunction(_ pixels: UnsafeMutablePointer<UInt32>, _ count: Int) {
        var (last, converted) = (UInt32(0), UInt32(0))
        for i in 0..<count {
            if pixels[i] != last {
                last = pixels[i]
                let color = self(premultiplied: SIMD4<Float>(PixelBlending.channels(last)))
                converted = PixelBlending.pack(SIMD4<UInt32>(color.rounded(.toNearestOrAwayFromZero)))
            }
            pixels[i] = converted
        }
    }
}

/// ICC 描述文件里用得到的部分
struct ICCProfile {
    /// 三原色到 XYZ（D50 白点）
    let toXYZ: Matrix3
    /// 编码值到线性光，三个通道共用一条曲线
    let decode: TransferFunction

    static let sRGB = ICCProfile(toXYZ: Matrix3(rows: ([0.436065674, 0.385147095, 0.143066406],
                                                       [0.222488403, 0.716873169, 0.060607910],
                                                       [0.013916016, 0.097076416, 0.714096069])), decode: .sRGB)

    private init(toXYZ: Matrix3, decode: TransferFunction) {
        (self.toXYZ, self.decode) = (toXYZ, decode)
    }

    var isCloseToSRGB: Bool { decode.isClose(to: .sRGB) && toXYZ.isClose(to: Self.sRGB.toXYZ) }

    init?(_ data: Data) {
        guard let reader = TagReader(data),
              let red = reader.point("rXYZ"), let green = reader.point("gXYZ"), let blue = reader.point("bXYZ") else { return nil }
        toXYZ = Matrix3(rows: ([red.x, green.x, blue.x], [red.y, green.y, blue.y], [red.z, green.z, blue.z]))
        let white = red + green + blue, d50 = SIMD3<Float>(0.96420, 1, 0.82491)
        guard (0..<3).allSatisfy({ abs(white[$0] - d50[$0]) <= 0.04 }) else { return nil }
        guard let curves = reader.curves() else { return nil }
        // 拟合不出来的、和 sRGB 几乎一样的，都直接用 sRGB 的曲线
        let decode = Self.singleFunction(for: curves) ?? .sRGB
        self.decode = decode.isClose(to: .sRGB) ? .sRGB : decode
    }

    /// 三条曲线各自拟合，挑一条对另外两条也最准的
    private static func singleFunction(for curves: [ToneCurve]) -> TransferFunction? {
        var best: TransferFunction?
        var smallest = Float.infinity
        for curve in curves {
            guard let fitted = curve.fitted(), let inverse = fitted.inverted() else { return nil }
            let error = curves.map { $0.roundTripError(inverse) }.reduce(0, max)
            if smallest > error {
                smallest = error
                best = fitted
            }
        }
        return best
    }
}

private struct TagReader {
    private let bytes: [UInt8]
    private var tags: [String: Range<Int>] = [:]

    init?(_ data: Data) {
        bytes = [UInt8](data)
        guard bytes.count >= 132, let count = integer(at: 128), count <= 1024 else { return nil }
        for i in 0..<count {
            let entry = 132 + 12 * i
            guard entry + 12 <= bytes.count, let start = integer(at: entry + 4), let size = integer(at: entry + 8), start + size <= bytes.count else { return nil }
            tags[String(decoding: bytes[entry..<entry + 4], as: UTF8.self)] = start..<start + size
        }
    }

    func point(_ name: String) -> SIMD3<Float>? {
        guard let tag = tags[name], tag.count >= 20, type(of: tag) == "XYZ " else { return nil }
        return [fixed(at: tag.lowerBound + 8), fixed(at: tag.lowerBound + 12), fixed(at: tag.lowerBound + 16)]
    }

    func curves() -> [ToneCurve]? {
        let parsed = ["rTRC", "gTRC", "bTRC"].compactMap { tags[$0].flatMap(curve) }
        return parsed.count == 3 ? parsed : nil
    }

    private func curve(_ tag: Range<Int>) -> ToneCurve? {
        guard tag.count >= 12 else { return nil }
        let start = tag.lowerBound
        switch type(of: tag) {
        case "curv":
            guard let count = integer(at: start + 8), tag.count >= 12 + 2 * count, count <= 1 << 20 else { return nil }
            if count == 0 { return .formula(TransferFunction(g: 1, a: 1, b: 0, c: 0, d: 0, e: 0, f: 0)) }
            let values = (0..<count).map { UInt16(bytes[start + 12 + 2 * $0]) << 8 | UInt16(bytes[start + 13 + 2 * $0]) }
            if count == 1 { return .formula(TransferFunction(g: Float(values[0]) / 256, a: 1, b: 0, c: 0, d: 0, e: 0, f: 0)) }
            return .table(values)
        case "para":
            let kind = Int(bytes[start + 8]) << 8 | Int(bytes[start + 9])
            let parameterCounts = [1, 3, 4, 5, 7]
            guard kind < parameterCounts.count, tag.count >= 12 + 4 * parameterCounts[kind] else { return nil }
            let p = (0..<parameterCounts[kind]).map { fixed(at: start + 12 + 4 * $0) }
            var f = TransferFunction(g: p[0], a: 1, b: 0, c: 0, d: 0, e: 0, f: 0)
            if kind >= 1 { (f.a, f.b) = (p[1], p[2]) }
            switch kind {
            case 1, 2:
                guard f.a != 0 else { return nil }
                f.d = -f.b / f.a
                if kind == 2 { (f.e, f.f) = (p[3], p[3]) }
            case 3: (f.c, f.d) = (p[3], p[4])
            case 4: (f.c, f.d, f.e, f.f) = (p[3], p[4], p[5], p[6])
            default: break
            }
            return f.isValid ? .formula(f) : nil
        default:
            return nil
        }
    }

    private func type(of tag: Range<Int>) -> String { String(decoding: bytes[tag.lowerBound..<tag.lowerBound + 4], as: UTF8.self) }

    private func integer(at offset: Int) -> Int? {
        guard offset + 4 <= bytes.count else { return nil }
        return bytes[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
    }

    private func fixed(at offset: Int) -> Float {
        Float(Int32(truncatingIfNeeded: bytes[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) })) * (1 / 65536)
    }
}
