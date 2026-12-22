import AppKit
import InputLogic

/// 按键解释完之后的去处
protocol KeyInterpreterClient: AnyObject {
    /// 把事件交给系统的输入法和按键绑定，它们会同步回调 `insertText` / `setMarkedText` / `doCommand`
    func interpret(_ event: NSEvent)
    /// keydown。commands 是系统按键绑定给出的编辑命令。返回 true = 处理掉了，这次按键带的字符不再插入
    func deliverKeyDown(_ event: NSEvent, commands: [Selector]) -> Bool
    func insertCommitted(_ text: [UInt16])
    func updatePreedit(_ text: [UInt16], selection: Range<Int>)
    func clearPreedit()
    /// 还没上屏的那段原样上屏，组字到此为止
    func finishComposition()
    /// 让系统输入法丢掉它手里那段还没上屏的文字
    func discardInputMethodText()
}

/// 一次按键里"输入法说了什么"和"终端该收到什么"之间的翻译，规则照 Chromium 的
/// RenderWidgetHostViewCocoa -keyEvent:wasKeyEquivalent:。
///
/// 系统在 `interpret` 里就同步回调了，但不能收到一个往下发一个：终端总要先看到 keydown，再看到
/// 输入法的结果，而 keydown 被处理掉之后，随后的字符要作废。所以先攒着，解释完再按固定次序发。
final class KeyInterpreter {
    weak var client: KeyInterpreterClient?

    /// 还没上屏的预编辑文字（拼音还没选字的那一段）
    private(set) var markedText: [UInt16] = []
    private(set) var markedSelection = 0..<0
    var hasMarkedText: Bool { !markedText.isEmpty }

    private var isInterpreting = false
    private var pendingText: [UInt16] = []
    private var pendingCommands: [Selector] = []
    private var sawCommand = false
    private var unmarkRequested = false
    private var markedTextChanged = false

    // MARK: 系统回调

    func insertText(_ text: [UInt16]) {
        markedText = []
        if isInterpreting {
            pendingText += text
        } else {
            client?.insertCommitted(text)          // 用鼠标点候选字、表情面板、听写：不在按键过程中
        }
    }

    func setMarkedText(_ text: [UInt16], selection: Range<Int>) {
        markedText = text
        markedSelection = selection
        if isInterpreting {
            markedTextChanged = true
        } else if text.isEmpty {
            client?.clearPreedit()
        } else {
            client?.updatePreedit(text, selection: selection)
        }
    }

    func unmarkText() {
        guard hasMarkedText else { return }
        markedText = []
        if isInterpreting { unmarkRequested = true } else { client?.finishComposition() }
    }

    /// 返回 false：不在按键过程中，调用方直接执行这条命令
    func doCommand(_ selector: Selector) -> Bool {
        guard isInterpreting else { return false }
        if selector == Selector(("noop:")) { return true }       // 系统用它表示"这个键没有对应的命令"
        sawCommand = true
        // insertNewline: / insertTab: 这类是"插入一个字符"，走字符那条路
        if !NSStringFromSelector(selector).hasPrefix("insert") { pendingCommands.append(selector) }
        return true
    }

    // MARK: 按键

    enum Outcome {
        case handled
        /// 输入法占用了这次按键：不能再当菜单快捷键用
        case takenByInputMethod
        case unhandled
    }

    func keyDown(_ event: NSEvent) -> Outcome {
        guard let client else { return .unhandled }
        let wasComposing = hasMarkedText
        pendingText = []
        pendingCommands = []
        sawCommand = false
        unmarkRequested = false
        markedTextChanged = false

        isInterpreting = true
        client.interpret(event)
        isInterpreting = false

        let byInputMethod = hasMarkedText || wasComposing || pendingText.count > 1
        var handled = client.deliverKeyDown(event, commands: byInputMethod ? [] : pendingCommands)

        if handled, hasMarkedText, !wasComposing {
            // Option+U 这类既是死键又是终端的 Meta 键：已经按 Meta 发出去了，死键留下的重音符就不要了
            markedText = []
            client.discardInputMethodText()
            return .handled
        }

        let committed = pendingText.count > (hasMarkedText || wasComposing ? 0 : 1)
        if committed { client.insertCommitted(pendingText) }
        if hasMarkedText {
            if markedTextChanged || !wasComposing { client.updatePreedit(markedText, selection: markedSelection) }
        } else if wasComposing, !committed {
            if unmarkRequested { client.finishComposition() } else { client.clearPreedit() }
        }

        // 输入法结束了组字，但这个键它自己不要（比如日文输入法的方向键）：再当普通按键发一次
        let redelivers = byInputMethod && sawCommand && !hasMarkedText
        if redelivers { handled = client.deliverKeyDown(event, commands: pendingCommands) }

        if !hasMarkedText, !handled, let text = typedText(of: event, committed: committed, redelivered: redelivers) {
            client.insertCommitted(text)
        }
        if handled { return .handled }
        return byInputMethod && !redelivers ? .takenByInputMethod : .unhandled
    }

    /// 按键自己带的字符；没有或者不该插入时返回 nil
    private func typedText(of event: NSEvent, committed: Bool, redelivered: Bool) -> [UInt16]? {
        let key = NativeKeyEvent(event, kind: .keyDown)
        if !committed, pendingText.count == 1 { return KeypressText.inserted(by: key, typed: pendingText) }
        guard !committed || redelivered else { return nil }
        // 按着 Ctrl / Cmd 时系统不回调 insertText，得自己补
        let needsOwnText = !event.modifierFlags.isDisjoint(with: [.control, .command]) || (sawCommand && pendingCommands.isEmpty)
        return needsOwnText ? KeypressText.inserted(by: key) : nil
    }

    // MARK: 组字中断

    /// 点了鼠标、窗口失去焦点：还没选字的那段原样上屏
    func commitMarkedText() {
        guard hasMarkedText else { return }
        client?.finishComposition()
        compositionFinished()
    }

    /// 那段已经上了屏：这边和系统输入法都不用再留着
    func compositionFinished() {
        guard hasMarkedText else { return }
        markedText = []
        client?.discardInputMethodText()
    }
}

extension NativeKeyEvent {
    init(_ event: NSEvent, kind: Kind) {
        // 只按修饰键的事件没有字符，也问不得
        let isKey = kind != .flagsChanged
        self.init(kind: kind, keyCode: event.keyCode, characters: isKey ? Array((event.characters ?? "").utf16) : [],
                  modifierFlags: event.modifierFlags.rawValue, isRepeat: isKey && event.isARepeat)
    }
}
