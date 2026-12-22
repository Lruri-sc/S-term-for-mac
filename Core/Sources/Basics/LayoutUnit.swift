import Foundation

/// Blink 的排版单位：1/64 像素的定点数。整套排版在设备像素里做，取整规则必须和 Blink 一致，
/// 否则折行点、光标、底色会差出一两个像素。
public struct LayoutUnit: Hashable, Comparable {
    public static let denominator: Int32 = 64
    public var raw: Int32

    @inline(__always) public init(raw: Int32) { self.raw = raw }
    @inline(__always) public init(_ whole: Int) { raw = LayoutUnit.saturate(Double(whole) * 64) }
    /// 浮点数转定点：向零截断（对应 `LayoutUnit(float)`）
    @inline(__always) public init(_ value: Double) { raw = LayoutUnit.saturate((value * 64).rounded(.towardZero)) }
    /// 对应 `LayoutUnit::FromFloatCeil`
    @inline(__always) public static func ceil(_ value: Double) -> LayoutUnit { LayoutUnit(raw: saturate((value * 64).rounded(.up))) }
    /// 对应 `LayoutUnit::FromFloatFloor`
    @inline(__always) public static func floor(_ value: Double) -> LayoutUnit { LayoutUnit(raw: saturate((value * 64).rounded(.down))) }
    /// 对应 `LayoutUnit::FromFloatRound`
    @inline(__always) public static func round(_ value: Double) -> LayoutUnit { LayoutUnit(raw: saturate((value * 64).rounded(.toNearestOrAwayFromZero))) }

    public static let zero = LayoutUnit(raw: 0)

    @inline(__always) public var double: Double { Double(raw) / 64 }
    /// 向下取整到整像素
    @inline(__always) public var floorInt: Int { Int(raw >> 6) }
    /// 向上取整到整像素
    @inline(__always) public var ceilInt: Int { Int((Int64(raw) + 63) >> 6) }
    /// 四舍五入到整像素（.5 向上），对应 `LayoutUnit::Round`
    @inline(__always) public var roundInt: Int { Int((Int64(raw) + 32) >> 6) }

    @inline(__always) public static func < (a: LayoutUnit, b: LayoutUnit) -> Bool { a.raw < b.raw }
    @inline(__always) public static func + (a: LayoutUnit, b: LayoutUnit) -> LayoutUnit { LayoutUnit(raw: clamp(Int64(a.raw) + Int64(b.raw))) }
    @inline(__always) public static func - (a: LayoutUnit, b: LayoutUnit) -> LayoutUnit { LayoutUnit(raw: clamp(Int64(a.raw) - Int64(b.raw))) }
    @inline(__always) public static func += (a: inout LayoutUnit, b: LayoutUnit) { a = a + b }
    @inline(__always) public static func -= (a: inout LayoutUnit, b: LayoutUnit) { a = a - b }
    @inline(__always) public static prefix func - (a: LayoutUnit) -> LayoutUnit { LayoutUnit(raw: clamp(-Int64(a.raw))) }

    @inline(__always) private static func clamp(_ v: Int64) -> Int32 { Int32(max(Int64(Int32.min), min(Int64(Int32.max), v))) }
    @inline(__always) private static func saturate(_ v: Double) -> Int32 {
        if v.isNaN { return 0 }
        return Int32(max(Double(Int32.min), min(Double(Int32.max), v)))
    }
}
