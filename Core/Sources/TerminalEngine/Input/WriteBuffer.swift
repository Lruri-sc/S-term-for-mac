/// 写入口（WriteBuffer）。原版在这里排队、按时间片分批解析；这里当场解析完，只保留排队的语义：
/// 解析途中回调里又写进来的数据接在后面，由最外层那次写入一并处理。
final class WriteBuffer {
    private let inputHandler: InputHandler
    private var isParsing = false
    private var pending: [[UInt16]] = []

    /// 一次写入全部处理完之后
    var onWriteParsed: (() -> Void)?

    init(_ inputHandler: InputHandler) {
        self.inputHandler = inputHandler
    }

    func write(_ data: UnsafeBufferPointer<UInt16>) {
        if isParsing {
            pending.append(Array(data))
        } else {
            parseAll { inputHandler.parse(data) }
        }
    }

    func write(_ data: UnsafeBufferPointer<UInt32>) {
        if isParsing {
            var units: [UInt16] = []
            if let base = data.baseAddress {
                units.append(codePoints: base, 0, data.count)
            }
            pending.append(units)
        } else {
            parseAll { inputHandler.parse(data) }
        }
    }

    private func parseAll(_ parseFirst: () -> Void) {
        isParsing = true
        parseFirst()
        while !pending.isEmpty {
            pending.removeFirst().withUnsafeBufferPointer(inputHandler.parse)
        }
        isParsing = false
        onWriteParsed?()
    }
}
