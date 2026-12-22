import AppKit
import XCTest
@testable import TerminalUI

/// 用假的输入法回调验证：终端先看到 keydown，再看到输入法的结果；被处理掉的按键不再插入字符。
final class KeyInterpreterTests: XCTestCase {
    private var client: FakeClient!
    private var keys: KeyInterpreter!

    override func setUp() {
        client = FakeClient()
        keys = KeyInterpreter()
        keys.client = client
        client.keys = keys
    }

    // MARK: 直接打字

    func testPlainLetterIsInsertedAfterKeyDown() {
        client.inputMethod = { $0.insertText(utf16("a")) }
        XCTAssertEqual(press("a"), .unhandled)
        XCTAssertEqual(client.log, ["key a", "commit a"])
    }

    func testHandledKeyDownSwallowsItsCharacter() {
        client.inputMethod = { $0.insertText(utf16("a")) }
        client.handles = true
        XCTAssertEqual(press("a"), .handled)
        XCTAssertEqual(client.log, ["key a"])
    }

    func testEnterRunsAsInsertCommandAndIsNotTypedTwice() {
        client.inputMethod = { _ = $0.doCommand(#selector(NSResponder.insertNewline(_:))) }
        client.handles = true
        XCTAssertEqual(press("\r", keyCode: 36), .handled)
        XCTAssertEqual(client.log, ["key \r"])
        // 控制字符即使没人处理也不当文字插进去
        client.log = []
        client.handles = false
        XCTAssertEqual(press("\r", keyCode: 36), .unhandled)
        XCTAssertEqual(client.log, ["key \r"])
    }

    func testCursorKeyCarriesItsEditingCommand() {
        client.inputMethod = { _ = $0.doCommand(#selector(NSResponder.moveLeft(_:))) }
        _ = press("\u{F702}", keyCode: 123)
        XCTAssertEqual(client.log, ["key \u{F702} [moveLeft:]"])
    }

    func testNoopCommandIsIgnored() {
        client.inputMethod = { _ = $0.doCommand(Selector(("noop:"))) }
        _ = press("c", modifiers: .command)
        XCTAssertEqual(client.log, ["key c"])
    }

    func testMultiUnitInsertionIsCommittedAsText() {
        client.inputMethod = { $0.insertText(utf16("😀")) }
        XCTAssertEqual(press("x"), .takenByInputMethod)
        XCTAssertEqual(client.log, ["key x", "commit 😀"])
    }

    // MARK: 修饰键

    func testCommandAndControlLettersAreNotTyped() {
        _ = press("v", modifiers: .command)
        _ = press("\u{16}", modifiers: .control)
        XCTAssertEqual(client.log, ["key v", "key \u{16}"])
    }

    func testControlPunctuationWithoutCommandIsNotTyped() {
        client.inputMethod = { _ = $0.doCommand(Selector(("noop:"))) }
        _ = press(",", modifiers: .control)
        XCTAssertEqual(client.log, ["key ,"])
    }

    func testNonASCIIWithControlIsTyped() {
        // 俄语布局 Ctrl+Option 组合给出的非 ASCII 字符，浏览器照插
        _ = press("ф", modifiers: [.control, .option])
        XCTAssertEqual(client.log, ["key ф", "commit ф"])
    }

    func testFunctionKeyCodePointsAreNeverTyped() {
        client.inputMethod = { _ = $0.doCommand(#selector(NSResponder.moveToLeftEndOfLine(_:))) }
        _ = press("\u{F702}", keyCode: 123, modifiers: [.control, .function])
        _ = press("\u{F702}", keyCode: 123, modifiers: [.command, .function])
        XCTAssertEqual(client.log, ["key \u{F702} [moveToLeftEndOfLine:]", "key \u{F702} [moveToLeftEndOfLine:]"])
    }

    func testCharacterOutsideBMPWithControlIsTypedWhole() {
        _ = press("𝒜", modifiers: [.control, .option])
        XCTAssertEqual(client.log, ["key 𝒜", "commit 𝒜"])
    }

    // MARK: 组字

    func testPinyinComposeThenCommitWithSpace() {
        client.inputMethod = { $0.setMarkedText(utf16("n"), selection: 1..<1) }
        XCTAssertEqual(press("n"), .takenByInputMethod)
        client.inputMethod = { $0.setMarkedText(utf16("ni"), selection: 2..<2) }
        XCTAssertEqual(press("i"), .takenByInputMethod)
        client.inputMethod = { $0.insertText(utf16("你")) }
        XCTAssertEqual(press(" "), .takenByInputMethod)
        XCTAssertEqual(client.log, ["key n", "preedit n 1", "key i", "preedit ni 2", "key  ", "commit 你"])
        XCTAssertFalse(keys.hasMarkedText)
    }

    func testCancelCompositionWithEscape() {
        compose("ni")
        client.inputMethod = { $0.setMarkedText([], selection: 0..<0) }
        XCTAssertEqual(press("\u{1B}", keyCode: 53), .takenByInputMethod)
        XCTAssertEqual(client.log, ["key \u{1B}", "clear"])
    }

    func testUnmarkKeepsRawText() {
        compose("ni")
        client.inputMethod = { $0.unmarkText() }
        _ = press("\r", keyCode: 36)
        XCTAssertEqual(client.log, ["key \r", "finish"])
    }

    func testCommitAndStartNextCompositionInOneKey() {
        compose("ni")
        client.inputMethod = {
            $0.insertText(utf16("你"))
            $0.setMarkedText(utf16("h"), selection: 1..<1)
        }
        _ = press("h")
        XCTAssertEqual(client.log, ["key h", "commit 你", "preedit h 1"])
        XCTAssertTrue(keys.hasMarkedText)
    }

    func testCommandKeyDuringCompositionNeverReachesMenu() {
        compose("ni")
        XCTAssertEqual(press("v", modifiers: .command), .takenByInputMethod)
        XCTAssertEqual(client.log, ["key v"])
        XCTAssertTrue(keys.hasMarkedText)
    }

    func testKeyRefusedByInputMethodIsRedelivered() {
        // 日文输入法按方向键：先把组字上屏，方向键自己不要，交还给应用
        compose("あ")
        client.inputMethod = {
            $0.unmarkText()
            _ = $0.doCommand(#selector(NSResponder.moveLeft(_:)))
        }
        XCTAssertEqual(press("\u{F702}", keyCode: 123), .unhandled)
        XCTAssertEqual(client.log, ["key \u{F702}", "finish", "key \u{F702} [moveLeft:]"])
    }

    func testMetaKeyThatIsAlsoDeadKeyLeavesNoAccent() {
        client.inputMethod = { $0.setMarkedText(utf16("´"), selection: 1..<1) }
        client.handles = true
        XCTAssertEqual(press("", keyCode: 14, modifiers: .option), .handled)
        XCTAssertEqual(client.log, ["key ", "discard"])
        XCTAssertFalse(keys.hasMarkedText)
    }

    // MARK: 按键之外

    func testTextOutsideKeyEventIsCommittedDirectly() {
        keys.insertText(utf16("🎉"))
        XCTAssertEqual(client.log, ["commit 🎉"])
        XCTAssertFalse(keys.doCommand(#selector(NSResponder.moveLeft(_:))))
    }

    func testCandidatePickedWithMouse() {
        compose("ni")
        keys.insertText(utf16("泥"))
        XCTAssertEqual(client.log, ["commit 泥"])
    }

    func testMouseDownOrFocusLossCommitsRawText() {
        compose("ni")
        keys.commitMarkedText()
        XCTAssertEqual(client.log, ["finish", "discard"])
        keys.commitMarkedText()
        XCTAssertEqual(client.log.count, 2)
    }

    // MARK: 工具

    private func compose(_ text: String) {
        client.inputMethod = { $0.setMarkedText(utf16(text), selection: text.utf16.count..<text.utf16.count) }
        _ = press(text)
        client.inputMethod = { _ in }
        client.log = []
    }

    private func press(_ characters: String, keyCode: UInt16 = 0, modifiers: NSEvent.ModifierFlags = []) -> KeyInterpreter.Outcome {
        keys.keyDown(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                                      characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)!)
    }
}

private func utf16(_ text: String) -> [UInt16] { Array(text.utf16) }
private func string(_ units: [UInt16]) -> String { String(decoding: units, as: UTF16.self) }

private final class FakeClient: KeyInterpreterClient {
    weak var keys: KeyInterpreter?
    var inputMethod: (KeyInterpreter) -> Void = { _ in }
    var handles = false
    var log: [String] = []

    func interpret(_ event: NSEvent) { keys.map(inputMethod) }

    func deliverKeyDown(_ event: NSEvent, commands: [Selector]) -> Bool {
        let names = commands.map(NSStringFromSelector)
        log.append("key " + (event.characters ?? "") + (names.isEmpty ? "" : " [" + names.joined(separator: " ") + "]"))
        return handles
    }

    func insertCommitted(_ text: [UInt16]) { log.append("commit " + string(text)) }
    func updatePreedit(_ text: [UInt16], selection: Range<Int>) { log.append("preedit \(string(text)) \(selection.lowerBound)") }
    func clearPreedit() { log.append("clear") }
    func finishComposition() { log.append("finish") }
    func discardInputMethodText() { log.append("discard") }
}
