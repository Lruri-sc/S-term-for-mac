/// 光栅化好的一个字形。`left` / `top` 是左上角相对基线原点的整数偏移，y 向下。
final class GlyphMask {
    enum Format {
        /// 每像素 1 字节的覆盖率（已经过浓淡修正）
        case coverage
        /// 预乘 BGRA
        case color
    }

    let format: Format
    let left: Int, top: Int, width: Int, height: Int
    let bytesPerRow: Int
    let bytes: UnsafeMutableRawPointer
    /// 缓存淘汰用：最近一次被用到的时刻
    var lastUse: UInt64 = 0

    /// 混合时一次读 8 个字节，从行中间起读时会越过末尾
    private static let slack = 8

    var byteCount: Int { bytesPerRow * height + Self.slack }

    init(format: Format, left: Int, top: Int, width: Int, height: Int) {
        self.format = format
        (self.left, self.top, self.width, self.height) = (left, top, width, height)
        bytesPerRow = format == .coverage ? width : width * 4
        let count = bytesPerRow * height + Self.slack
        bytes = .allocate(byteCount: count, alignment: 16)
        bytes.initializeMemory(as: UInt8.self, repeating: 0, count: count)
    }

    deinit { bytes.deallocate() }
}
