/// 整数设备像素矩形，左上原点，y 向下。
public struct PixelRect: Hashable {
    public var x: Int, y: Int, width: Int, height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }

    /// 由四条边构造，反了的边当成空矩形
    public init(left: Int, top: Int, right: Int, bottom: Int) {
        self.init(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top))
    }

    public var right: Int { x + width }
    public var bottom: Int { y + height }
    public var isEmpty: Bool { width <= 0 || height <= 0 }

    /// 两个矩形的公共部分，不相交时为空
    public func intersection(_ other: PixelRect) -> PixelRect {
        PixelRect(left: max(x, other.x), top: max(y, other.y), right: min(right, other.right), bottom: min(bottom, other.bottom))
    }

    /// 同时盖住两个矩形的最小矩形；空矩形不参与
    public func union(_ other: PixelRect) -> PixelRect {
        if isEmpty { return other }
        if other.isEmpty { return self }
        return PixelRect(left: min(x, other.x), top: min(y, other.y), right: max(right, other.right), bottom: max(bottom, other.bottom))
    }
}

/// 小数设备像素矩形。
public struct DeviceRect: Hashable {
    public var x: Double, y: Double, width: Double, height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }

    public init(_ r: PixelRect) {
        self.init(x: Double(r.x), y: Double(r.y), width: Double(r.width), height: Double(r.height))
    }

    /// 由四条边构造
    init(left: Double, top: Double, right: Double, bottom: Double) {
        self.init(x: left, y: top, width: right - left, height: bottom - top)
    }

    public var right: Double { x + width }
    public var bottom: Double { y + height }
    public var isEmpty: Bool { !(width > 0 && height > 0) }

    /// 同时盖住两个矩形的最小矩形；空矩形不参与
    func union(_ other: DeviceRect) -> DeviceRect {
        if isEmpty { return other }
        if other.isEmpty { return self }
        return DeviceRect(left: min(x, other.x), top: min(y, other.y), right: max(right, other.right), bottom: max(bottom, other.bottom))
    }

    /// 四条边都在整像素上时，就是那块整像素矩形
    var wholePixels: PixelRect? {
        let pixels = enclosingPixels
        return DeviceRect(pixels) == self ? pixels : nil
    }

    /// 沾到的所有像素
    var enclosingPixels: PixelRect {
        PixelRect(left: Int(x.rounded(.down)), top: Int(y.rounded(.down)), right: Int(right.rounded(.up)), bottom: Int(bottom.rounded(.up)))
    }
}
