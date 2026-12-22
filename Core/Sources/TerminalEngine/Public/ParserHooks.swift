/// 自定义序列处理函数（= term.parser）。同一条序列后登记的先问，返回 true 表示已处理、
/// 不再往下传；都返回 false 才轮到引擎自己处理。
///
/// CSI / DCS 的参数按 `;` 分组，组内第一个是参数本身（没写是 0），后面是冒号子参数（没写是 -1）：
/// `1;4:3;58::2` → [[1], [4, 3], [58, -1, 2]]。
public final class ParserHooks {
    private let inputHandler: InputHandler

    init(_ inputHandler: InputHandler) {
        self.inputHandler = inputHandler
    }

    /// CSI [prefix] Pm [intermediates] final
    @discardableResult
    public func registerCsiHandler(prefix: String = "", intermediates: String = "", final: String,
                                   _ handler: @escaping ([[Int]]) -> Bool) -> HandlerRegistration {
        let ident = EscapeSequenceParser.identifier(prefix: prefix, intermediates: intermediates, final: final)
        // 窗口操作要 windowOptions 放行才交给自定义处理函数，默认一项都不放行，直接算处理过
        let isWindowOption = prefix.isEmpty && intermediates.isEmpty && final == "t"
        return inputHandler.parser.csiHandlers.register(ident, isWindowOption ? { _ in true } : handler)
    }

    /// ESC [intermediates] final
    @discardableResult
    public func registerEscHandler(intermediates: String = "", final: String,
                                   _ handler: @escaping () -> Bool) -> HandlerRegistration {
        let ident = EscapeSequenceParser.identifier(intermediates: intermediates, final: final, finalRange: 0x30...0x7E)
        return inputHandler.parser.escHandlers.register(ident, handler)
    }

    /// DCS [prefix] Pm [intermediates] final Pt ST，handler 收到 Pt 和参数。超过一千万个 UTF-16 单元的整条作废
    @discardableResult
    public func registerDcsHandler(prefix: String = "", intermediates: String = "", final: String,
                                   _ handler: @escaping (String, [[Int]]) -> Bool) -> HandlerRegistration {
        let ident = EscapeSequenceParser.identifier(prefix: prefix, intermediates: intermediates, final: final)
        return inputHandler.parser.dcsParser.handlers.register(ident, handler)
    }

    /// OSC id ; Pt ST，handler 收到 Pt。长度限制同 DCS
    @discardableResult
    public func registerOscHandler(_ id: Int, _ handler: @escaping (String) -> Bool) -> HandlerRegistration {
        inputHandler.parser.oscParser.handlers.register(UInt32(id), handler)
    }
}
