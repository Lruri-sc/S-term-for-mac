/// 按当前 Unicode 版本算字符宽度和拼接关系（UnicodeService）。
///
/// charProperties 的编码：状态 << 3 | 宽度 << 1 | 是否并进前一个字符。
final class UnicodeService {
    private static let providers = [UnicodeVersion.v6, UnicodeVersion.v11, UnicodeVersion.emoji]
    /// 状态里的一个标记：这个字在行尾放不下，没写进去
    static let dropped: UInt32 = 1 << 26
    private(set) var activeProvider = UnicodeVersion.v6

    /// 当前版本名，"6"、"11" 或 "emoji"
    var activeVersion: String {
        get { activeProvider.name }
        set {
            guard let provider = UnicodeService.providers.first(where: { $0.name == newValue }) else {
                preconditionFailure("没有 Unicode 版本 \(newValue)")
            }
            activeProvider = provider
        }
    }

    @inline(__always)
    static func extractShouldJoin(_ value: UInt32) -> Bool {
        value & 1 != 0
    }

    @inline(__always)
    static func extractWidth(_ value: UInt32) -> UInt32 {
        value >> 1 & 0x3
    }

    @inline(__always)
    static func createPropertyValue(_ state: UInt32, _ width: UInt32, _ shouldJoin: Bool = false) -> UInt32 {
        (state & 0xFF_FFFF) << 3 | (width & 3) << 1 | (shouldJoin ? 1 : 0)
    }
}
