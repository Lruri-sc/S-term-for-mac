/// ANSI / DEC 序列解析器（EscapeSequenceParser）：逐个码点走转移表，把动作派给 InputHandler。
///
/// 原版把内置处理函数也登记在同一张表里，这里内置的走 InputHandler 里的 switch（热路径不查表、
/// 不调闭包），只有自定义处理函数登记在 HandlerList 里，并且先于内置的被询问 —— 效果和原版一样。
final class EscapeSequenceParser {
    typealias CsiHandler = ([[Int]]) -> Bool
    typealias EscHandler = () -> Bool

    /// 组合字符拼接要用的状态：上一个打印字符的 charProperties，中间隔了控制序列就清零
    var precedingJoinState: UInt32 = 0

    private(set) var currentState = ParserState.GROUND
    /// 收集到的前缀和中间字节
    private(set) var collect: UInt32 = 0
    let params = Params()

    let csiHandlers = HandlerList<CsiHandler>()
    let escHandlers = HandlerList<EscHandler>()
    let oscParser = OscParser()
    let dcsParser = DcsParser()

    private let transitions = VT500_TRANSITION_TABLE

    init() {
        params.resetToZDM()
    }

    func reset() {
        currentState = ParserState.GROUND
        oscParser.reset()
        dcsParser.reset()
        clearSequence()
        precedingJoinState = 0
    }

    @inline(__always)
    private func clearSequence() {
        params.resetToZDM()
        collect = 0
    }

    /// 把前缀、中间字节、结尾字节拼成标识：每字节 8 位，结尾字节在最低位
    static func identifier(prefix: String = "", intermediates: String = "", final: String,
                           finalRange: ClosedRange<UInt8> = 0x40...0x7E) -> UInt32 {
        precondition(prefix.utf8.count <= 1 && prefix.utf8.allSatisfy { (0x3C...0x3F).contains($0) },
                     "前缀最多一个字节，范围 0x3c .. 0x3f")
        precondition(intermediates.utf8.count <= 2 && intermediates.utf8.allSatisfy { (0x20...0x2F).contains($0) },
                     "中间字节最多两个，范围 0x20 .. 0x2f")
        precondition(final.utf8.count == 1 && final.utf8.allSatisfy(finalRange.contains),
                     "结尾必须是 \(finalRange) 里的一个字节")
        return (prefix + intermediates + final).utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }

    /// 解析一段码点。状态留在自己身上，序列可以跨多次调用
    func parse(_ data: UnsafePointer<UInt32>, _ length: Int, _ inputHandler: InputHandler) {
        var i = 0
        while i < length {
            var code = data[i]
            let index = UInt32(currentState) << TransitionTable.INDEX_STATE_SHIFT
                | (code < NON_ASCII_PRINTABLE ? code : NON_ASCII_PRINTABLE)
            var transition = transitions[Int(index)]

            switch transition >> TransitionTable.TRANSITION_ACTION_SHIFT {
            case ParserAction.PRINT:
                var end = i + 1
                while end < length {
                    code = data[end]
                    if code < 0x20 || (code > 0x7E && code < NON_ASCII_PRINTABLE) { break }
                    end += 1
                }
                inputHandler.print(data, i, end)
                i = end - 1

            case ParserAction.EXECUTE:
                inputHandler.execute(code)
                precedingJoinState = 0

            case ParserAction.CSI_DISPATCH:
                let ident = collect << 8 | code
                if !dispatchToCsiHandlers(ident) {
                    inputHandler.dispatchCsi(ident, params)
                }
                precedingJoinState = 0

            case ParserAction.PARAM:
                repeat {
                    switch code {
                    case 0x3B:
                        params.addParam(0)
                    case 0x3A:
                        params.addSubParam(-1)
                    default:
                        params.addDigit(Int32(bitPattern: code) - 48)
                    }
                    i += 1
                    if i >= length { break }
                    code = data[i]
                } while code > 0x2F && code < 0x3C
                i -= 1

            case ParserAction.COLLECT:
                collect = collect << 8 | code

            case ParserAction.ESC_DISPATCH:
                let ident = collect << 8 | code
                if !escHandlers.dispatch(ident, { $0() }) {
                    inputHandler.dispatchEsc(ident)
                }
                precedingJoinState = 0

            case ParserAction.CLEAR:
                clearSequence()

            case ParserAction.DCS_HOOK:
                dcsParser.hook(collect << 8 | code, params)

            case ParserAction.DCS_PUT:
                var end = i + 1
                while end < length {
                    code = data[end]
                    if code == 0x18 || code == 0x1A || code == 0x1B || (code > 0x7F && code < NON_ASCII_PRINTABLE) {
                        break
                    }
                    end += 1
                }
                dcsParser.put(data, i, end)
                i = end - 1

            case ParserAction.DCS_UNHOOK:
                dcsParser.unhook(code != 0x18 && code != 0x1A, inputHandler)
                // ESC 既是这一段的结束，也是 ESC \ 或下一条序列的开头
                if code == 0x1B { transition |= ParserState.ESCAPE }
                clearSequence()
                precedingJoinState = 0

            case ParserAction.OSC_START:
                oscParser.start()

            case ParserAction.OSC_PUT:
                var end = i + 1
                while end < length {
                    code = data[end]
                    if code < 0x20 || (code > 0x7F && code < NON_ASCII_PRINTABLE) { break }
                    end += 1
                }
                oscParser.put(data, i, end)
                i = end - 1

            case ParserAction.OSC_END:
                oscParser.end(code != 0x18 && code != 0x1A, inputHandler)
                if code == 0x1B { transition |= ParserState.ESCAPE }
                clearSequence()
                precedingJoinState = 0

            default:
                // IGNORE；ERROR 在原版里也只是打日志然后回到 GROUND
                break
            }

            currentState = transition & TransitionTable.TRANSITION_STATE_MASK
            i += 1
        }
    }

    @inline(__always)
    private func dispatchToCsiHandlers(_ ident: UInt32) -> Bool {
        guard csiHandlers.contains(ident) else { return false }
        let params = params.toArray()
        return csiHandlers.dispatch(ident) { $0(params) }
    }
}
