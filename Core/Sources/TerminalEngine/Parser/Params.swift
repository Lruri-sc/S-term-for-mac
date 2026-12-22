/// 序列参数（Params）：最多 32 个参数、32 个冒号子参数，数值夹到 2^31 - 1。
///
/// 空参数记 0，空子参数记 -1（占位，表示用默认值）。
final class Params {
    static let maxLength = 32
    static let maxSubParamsLength = 32
    private static let MAX_VALUE: Int32 = 0x7FFF_FFFF

    private(set) var length = 0
    private let params: UnsafeMutablePointer<Int32>
    private let subParams: UnsafeMutablePointer<Int32>
    private var subParamsLength = 0
    /// 每个参数的子参数区间：起点 << 8 | 终点
    private let subParamsIdx: UnsafeMutablePointer<UInt16>
    private var rejectDigits = false
    private var rejectSubDigits = false
    private var digitIsSub = false

    init() {
        params = .allocate(capacity: Params.maxLength)
        params.initialize(repeating: 0, count: Params.maxLength)
        subParams = .allocate(capacity: Params.maxSubParamsLength)
        subParams.initialize(repeating: 0, count: Params.maxSubParamsLength)
        subParamsIdx = .allocate(capacity: Params.maxLength)
        subParamsIdx.initialize(repeating: 0, count: Params.maxLength)
    }

    deinit {
        params.deallocate()
        subParams.deallocate()
        subParamsIdx.deallocate()
    }

    /// 第 idx 个参数。调用方保证 idx < length
    @inline(__always)
    subscript(idx: Int) -> Int {
        assert(idx >= 0 && idx < Params.maxLength)
        return Int(params[idx])
    }

    /// 第 idx 个参数，0 当 1（原版到处写的 `params.params[0] || 1`）
    @inline(__always)
    func orOne(_ idx: Int) -> Int {
        let value = self[idx]
        return value == 0 ? 1 : value
    }

    /// 清空并放一个 0：每条序列都从"一个默认参数"开始（ZDM）
    @inline(__always)
    func resetToZDM() {
        params[0] = 0
        subParamsIdx[0] = 0
        length = 1
        subParamsLength = 0
        rejectDigits = false
        rejectSubDigits = false
        digitIsSub = false
    }

    func addParam(_ value: Int32) {
        digitIsSub = false
        if length >= Params.maxLength {
            rejectDigits = true
            return
        }
        subParamsIdx[length] = UInt16(subParamsLength << 8 | subParamsLength)
        params[length] = value
        length += 1
    }

    func addSubParam(_ value: Int32) {
        digitIsSub = true
        if length == 0 { return }
        if rejectDigits || subParamsLength >= Params.maxSubParamsLength {
            rejectSubDigits = true
            return
        }
        subParams[subParamsLength] = value
        subParamsLength += 1
        subParamsIdx[length - 1] += 1
    }

    @inline(__always)
    func addDigit(_ value: Int32) {
        if rejectDigits { return }
        if digitIsSub {
            if rejectSubDigits || subParamsLength == 0 { return }
            append(value, to: subParams + (subParamsLength - 1))
        } else if length != 0 {
            append(value, to: params + (length - 1))
        }
    }

    @inline(__always)
    private func append(_ digit: Int32, to slot: UnsafeMutablePointer<Int32>) {
        let current = slot.pointee
        if current == -1 {
            slot.pointee = digit
        } else {
            slot.pointee = Int32(min(Int64(current) * 10 + Int64(digit), Int64(Params.MAX_VALUE)))
        }
    }

    /// 第 idx 个参数带的子参数，没有就是空的。内容是借用的，别留到下一条序列
    @inline(__always)
    func getSubParams(_ idx: Int) -> UnsafeBufferPointer<Int32> {
        let start = Int(subParamsIdx[idx] >> 8)
        let end = Int(subParamsIdx[idx] & 0xFF)
        return UnsafeBufferPointer(start: subParams + start, count: end - start)
    }

    /// 给自定义处理函数的形式：每个参数后面跟着它的子参数，`1;2:3:4;5::6` → [[1], [2, 3, 4], [5, -1, 6]]
    func toArray() -> [[Int]] {
        (0..<length).map { [Int(params[$0])] + getSubParams($0).map { Int($0) } }
    }
}
