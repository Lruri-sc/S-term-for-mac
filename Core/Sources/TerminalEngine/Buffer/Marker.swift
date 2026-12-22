/// 跟着缓冲区内容走的行标记（Marker）。目前只有 OSC 8 链接用它判断自己所在的行还在不在。
final class Marker {
    /// 绝对行号；所在的行没了之后是 -1
    var line: Int
    private(set) var isDisposed = false
    /// 标记作废时通知持有者
    var onDispose: (() -> Void)?

    init(_ line: Int) {
        self.line = line
    }

    func dispose() {
        if isDisposed { return }
        isDisposed = true
        line = -1
        onDispose?()
        onDispose = nil
    }
}
