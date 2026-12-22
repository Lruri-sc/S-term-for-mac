import Foundation

/// sRGB 颜色，分量 0...255，alpha 0...1（非预乘）。
public struct RGBA: Hashable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8
    public var a: Double

    @inline(__always) public init(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    /// 0xRRGGBB
    @inline(__always) public init(rgb: UInt32, a: Double = 1) {
        self.init(UInt8(truncatingIfNeeded: rgb >> 16), UInt8(truncatingIfNeeded: rgb >> 8), UInt8(truncatingIfNeeded: rgb), a)
    }

    @inline(__always) public var rgb: UInt32 { UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b) }
    public static let black = RGBA(0, 0, 0)
    public static let white = RGBA(255, 255, 255)
    public static let clear = RGBA(0, 0, 0, 0)
}
