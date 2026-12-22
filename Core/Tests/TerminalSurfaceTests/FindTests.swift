import InputLogic
import XCTest
@_spi(Inspection) @testable import TerminalSurface

/// 查找条：找字、在框里编辑
final class FindTests: XCTestCase {
    private var stage: Stage!
    private var find: Inspector.FindState { stage.inspector.find }
    private var value: String { String(decoding: find.value, as: UTF16.self) }
    private var counter: String { String(decoding: find.counter, as: UTF16.self) }

    override func setUp() { stage = Stage() }
    override func tearDown() { stage = nil }

    // MARK: 找

    func testMatchesFromNewestToOldest() {
        stage.write((1...120).map { "row \($0) needle-\($0 % 10) Text\r\n" }.joined())
        stage.perform(.find)
        XCTAssertTrue(stage.surface.isFindFieldFocused)
        stage.type("NEEDLE-7")
        XCTAssertEqual(counter, "1/12")
        XCTAssertTrue(isVisible("row 117"))
        stage.press(.named(.enter))
        XCTAssertEqual(counter, "2/12")
        for _ in 0..<10 { stage.perform(.findNext) }
        XCTAssertEqual(counter, "12/12")
        XCTAssertTrue(isVisible("row 7"))
        XCTAssertGreaterThan(stage.gapToBottom, 500)
        stage.perform(.findNext)
        XCTAssertEqual(counter, "1/12", "找到头绕回最新的一处")
        stage.press(.named(.enter), .shift)
        XCTAssertEqual(counter, "12/12")
        XCTAssertFalse(stage.hasStalePixels)
        XCTAssertEqual(stage.takeSent(), "", "框里打的字不会漏进 shell")
    }

    func testNewOutputKeepsTheCurrentMatch() {
        stage.write((1...120).map { "row \($0) text\r\n" }.joined())
        stage.perform(.find)
        stage.type("row 12")
        XCTAssertEqual(counter, "1/2")
        stage.write("new row 12 arrives\r\n")
        XCTAssertEqual(counter, "2/3")
        stage.perform(.selectAll)
        stage.type("zzz")
        XCTAssertEqual(counter, "0")
    }

    func testEscapeReturnsToTheTerminal() {
        openField("abc")
        stage.press(.named(.escape))
        XCTAssertFalse(find.isOpen)
        stage.type("k")
        XCTAssertEqual(stage.takeSent(), "k")
        XCTAssertFalse(stage.hasStalePixels)
    }

    func testCommandsGoToTheField() {
        stage.write("shell text")
        openField("abc")
        stage.perform(.selectAll)
        XCTAssertEqual(find.selection, 0..<3)
        stage.clipboard = "lookup"
        stage.perform(.paste)
        XCTAssertEqual(value, "lookup")
        XCTAssertEqual(stage.takeSent(), "")
    }

    // MARK: 在框里组字

    func testCompositionInTheField() {
        openField("ab")
        stage.compose("ni")
        XCTAssertEqual(value, "abni")
        stage.commit("你")
        XCTAssertEqual(value, "ab你")
    }

    /// 组到一半按 Esc 关掉，再打开、再删，不能出错
    func testClosingDuringComposition() {
        openField("ab")
        stage.compose("ni")
        stage.press(.named(.escape))
        XCTAssertFalse(find.isOpen)
        stage.perform(.find)
        stage.perform(.selectAll)
        _ = stage.surface.perform(editingCommand: "deleteBackward:")
        stage.settle()
        XCTAssertEqual(value, "")
        stage.compose("h")
        stage.commit("好")
        XCTAssertEqual(value, "好")
    }

    /// Tab 平时把键盘交还终端，组字时是输入法的
    func testTabDuringComposition() {
        openField("")
        stage.compose("ni")
        stage.press(.named(.tab), commands: "insertTab:")
        XCTAssertTrue(stage.surface.isFindFieldFocused)
        stage.commit("你")
        stage.press(.named(.tab))
        XCTAssertFalse(stage.surface.isFindFieldFocused)
        XCTAssertTrue(find.isOpen)
    }

    // MARK: 在框里编辑

    func testUndoAndRedo() {
        openField("one")
        edit("moveLeft:")
        edit("moveRight:")
        stage.type(" two")
        edit("undo:")
        XCTAssertEqual(value, "one")
        edit("redo:")
        XCTAssertEqual(value, "one two")
    }

    /// 框里打的字撤销完了，再撤销就轮到终端里敲的：早就发给程序了，只是键盘回到终端
    func testUndoReturnsToTheTerminal() {
        stage.type("x")
        stage.perform(.find)
        stage.type("a")
        edit("undo:")
        XCTAssertEqual(value, "")
        XCTAssertTrue(stage.surface.isFindFieldFocused)
        edit("undo:")
        XCTAssertFalse(stage.surface.isFindFieldFocused)
    }

    func testDeletingWords() {
        openField("one two  three")
        edit("deleteWordBackward:")
        XCTAssertEqual(value, "one two  ")
        edit("deleteToBeginningOfLine:")
        XCTAssertEqual(value, "")
    }

    /// ⌃T 交换两个字；挨着表情的话整个表情不能拆开
    func testTransposeKeepsEmojiWhole() {
        openField("ab")
        edit("transpose:")
        XCTAssertEqual(value, "ba")
        openField("a😀")
        edit("transpose:")
        XCTAssertEqual(value.unicodeScalars.count, 2)
        XCTAssertTrue(value.contains("😀"))
    }

    /// 空着时插入点按行高居中，有字之后跟着字走，两种算法取整差一个设备像素。数字量自原版截图
    func testCaretInAnEmptyField() {
        stage.perform(.find)
        XCTAssertEqual(stage.surface.textInput.caretRect.minY, 14.5)
        stage.type("t")
        XCTAssertEqual(stage.surface.textInput.caretRect.minY, 14)
        XCTAssertEqual(stage.surface.textInput.caretRect.height, 21.5)
    }

    /// 字比框长：跟着插入点滚；删短之后不能停在空白处
    func testFieldScrollsWithTheCaret() {
        openField(String(repeating: "long text ", count: 8))
        XCTAssertGreaterThan(find.scroll, 0)
        edit("moveToBeginningOfLine:")
        XCTAssertEqual(find.scroll, 0)
        edit("moveToEndOfLine:")
        XCTAssertGreaterThan(find.scroll, 0)
        stage.perform(.selectAll)
        stage.type("s")
        XCTAssertEqual(find.scroll, 0)
    }

    // MARK: 框里的字拖到别处

    /// 双击选出来的词：原处多出来的空格一起拿走，新的地方补上空格，选中的也包括补的
    func testMovingAWord() throws {
        openField("alpha beta gamma")
        moveSelection("beta", to: 1, isWord: true)
        XCTAssertEqual(value, "a beta lpha gamma")
        XCTAssertEqual(find.selection, 1..<7)
        edit("undo:")
        XCTAssertEqual(value, "alpha beta gamma")
        XCTAssertEqual(find.selection, 6..<10)
    }

    func testMovingLetters() throws {
        openField("alpha beta gamma")
        moveSelection("pha", to: 13, isWord: false)
        XCTAssertEqual(value, "albeta gaphamma")
        XCTAssertEqual(find.selection, 9..<12)
    }

    func testSpacesAroundMovedWords() {
        func text(_ units: [UInt16]) -> String { String(decoding: units, as: UTF16.self) }
        let cases = [("(b)", 1, "x "), ("(b)", 2, " x"), ("a b", 1, " x"), ("a b", 2, "x "), ("ab", 1, " x "), ("ab", 0, "x "), ("ab", 2, " x"), ("中文", 1, "x"), ("a.", 1, " x"), ("a\u{A0}b", 2, "x ")]
        for (base, offset, word) in cases {
            XCTAssertEqual(text(SmartSpacing.spaced(Array("x".utf16), at: offset, in: Array(base.utf16))), word, "\(base) 里的 \(offset)")
        }
        XCTAssertEqual(SmartSpacing.removal(of: 2..<3, from: Array("a b c".utf16)), 1..<3)
        XCTAssertEqual(SmartSpacing.removal(of: 0..<1, from: Array("a b".utf16)), 0..<2)
        XCTAssertEqual(SmartSpacing.removal(of: 0..<1, from: Array("ab".utf16)), 0..<1)
        XCTAssertEqual(SmartSpacing.removal(of: 1..<3, from: Array("a b".utf16)), 1..<3)
    }

    // MARK: 工具

    private func openField(_ text: String) {
        stage.perform(.find)
        stage.perform(.selectAll)
        if text.isEmpty { edit("deleteBackward:") } else { stage.commit(text) }
    }

    private func edit(_ command: String) {
        XCTAssertTrue(stage.surface.perform(editingCommand: command), command)
        stage.settle()
    }

    private func moveSelection(_ text: String, to offset: Int, isWord: Bool) {
        let start = (value as NSString).range(of: text)
        stage.surface.find.edit {
            $0.select(TextFieldModel.Selection(base: start.location, extent: start.location + start.length))
            $0.moveSelection(to: offset, isWord: isWord)
        }
        stage.settle()
    }

    private func isVisible(_ text: String) -> Bool { stage.visibleLines.contains { $0.hasPrefix(text + " ") } }
}
