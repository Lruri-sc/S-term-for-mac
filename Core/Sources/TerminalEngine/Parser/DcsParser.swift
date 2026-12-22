/// DCS 序列的分段解析（DcsParser）。同 OscParser，内容只攒一份
final class DcsParser {
    typealias Handler = (String, [[Int]]) -> Bool

    private var ident: UInt32 = 0
    private var params: [[Int]] = []
    private var data: [UInt16] = []
    private var hitLimit = false
    private var isHandled = false
    let handlers = HandlerList<Handler>()

    func reset() {
        ident = 0
        params = []
        data.removeAll(keepingCapacity: data.capacity <= 4096)
        hitLimit = false
        isHandled = false
    }

    func hook(_ ident: UInt32, _ params: Params) {
        reset()
        self.ident = ident
        let hasCustomHandler = handlers.contains(ident)
        isHandled = InputHandler.handlesDcs(ident) || hasCustomHandler
        if hasCustomHandler {
            // 只有一个 0 参数时原版换成预置的空参数，连带丢掉它的子参数
            self.params = params.length > 1 || params[0] != 0 ? params.toArray() : [[0]]
        }
    }

    func put(_ input: UnsafePointer<UInt32>, _ start: Int, _ end: Int) {
        if !isHandled || hitLimit { return }
        data.append(codePoints: input, start, end)
        if data.count > PAYLOAD_LIMIT {
            data = []
            hitLimit = true
        }
    }

    /// 序列结束。success 为假表示被 CAN / SUB 打断，不执行
    func unhook(_ success: Bool, _ inputHandler: InputHandler) {
        if success && isHandled && !hitLimit {
            let ident = ident
            let payload = data
            let params = params
            var text: String?
            let handled = handlers.dispatch(ident) { handler in
                let string = text ?? String(decoding: payload, as: UTF16.self)
                text = string
                return handler(string, params)
            }
            if !handled {
                inputHandler.dispatchDcs(ident, payload)
            }
        }
        reset()
    }
}
