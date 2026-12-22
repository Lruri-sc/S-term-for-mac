/// OSC 序列的分段解析：`编号 ; 内容`（OscParser）。
///
/// 原版给每个处理函数各攒一份内容，这里只攒一份，处理函数的先后和取舍不变。
final class OscParser {
    typealias Handler = (String) -> Bool

    private enum State {
        case start, id, payload, abort
    }

    private var state = State.start
    private var id = -1
    private var data: [UInt16] = []
    private var hitLimit = false
    /// 本条序列有没有人处理；没有就不必攒内容
    private var isHandled = false
    let handlers = HandlerList<Handler>()

    func reset() {
        state = .start
        id = -1
        data.removeAll(keepingCapacity: data.capacity <= 4096)
        hitLimit = false
        isHandled = false
    }

    func start() {
        reset()
        state = .id
    }

    /// 编号读完，内容开始
    private func beginPayload() {
        isHandled = id >= 0 && (InputHandler.handlesOsc(id) || handlers.contains(UInt32(id)))
    }

    func put(_ input: UnsafePointer<UInt32>, _ start: Int, _ end: Int) {
        var start = start
        if state == .id {
            while start < end {
                let code = input[start]
                start += 1
                if code == 0x3B {
                    state = .payload
                    beginPayload()
                    break
                }
                if code < 0x30 || code > 0x39 {
                    state = .abort
                    return
                }
                // 长得离谱的编号不会有人处理，夹住只是防溢出
                id = min(max(id, 0) * 10 + Int(code) - 48, Int(UInt32.max))
            }
        }
        if state == .payload && isHandled && !hitLimit && start < end {
            data.append(codePoints: input, start, end)
            if data.count > PAYLOAD_LIMIT {
                data = []
                hitLimit = true
            }
        }
    }

    /// 序列结束。success 为假表示被 CAN / SUB 打断，不执行
    func end(_ success: Bool, _ inputHandler: InputHandler) {
        if state == .start { return }
        if state == .id {
            beginPayload()
        }
        if state != .abort && success && isHandled && !hitLimit {
            let ident = id
            let payload = data
            var text: String?
            let handled = handlers.dispatch(UInt32(ident)) { handler in
                let string = text ?? String(decoding: payload, as: UTF16.self)
                text = string
                return handler(string)
            }
            if !handled {
                inputHandler.dispatchOsc(ident, payload)
            }
        }
        reset()
    }
}
