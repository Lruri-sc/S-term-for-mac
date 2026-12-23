import AppKit
import InputLogic
import TerminalHost
import TerminalSurface
import XCTest
@testable import TerminalUI

/// 输入法直接调的那几个方法。范围是输入法自己算的，不一定合法
final class TextInputTests: XCTestCase {
    private var surface: TerminalSurface!
    private var view: TerminalView!
    private let nowhere = NSRange(location: NSNotFound, length: 0)

    override func setUp() {
        surface = TerminalSurface(settings: Settings(), fontsDirectory: URL(fileURLWithPath: "/nonexistent"), width: 400, height: 300, devicePixelRatio: 1, host: nil)
        view = TerminalView(surface: surface, frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    }

    override func tearDown() {
        view.shutDown()
        (surface, view) = (nil, nil)
    }

    private func openFind(_ text: String) {
        surface.perform(.find)
        view.insertText(text, replacementRange: nowhere)
    }

    private var fieldText: String { String(decoding: surface.textInput.text, as: UTF16.self) }

    private func substring(_ location: Int, _ length: Int) -> (text: String?, range: NSRange) {
        var actual = nowhere
        let text = view.attributedSubstring(forProposedRange: NSRange(location: location, length: length), actualRange: &actual)
        return (text?.string, actual)
    }

    func testTextAroundTheCaret() {
        XCTAssertNil(substring(view.selectedRange().location - 1, 1).text, "终端里没有字，插入点前面是 -1")
        openFind("hello")
        XCTAssertEqual(substring(4, 1).text, "o")
        XCTAssertEqual(substring(1, .max).text, "ello")
        XCTAssertEqual(substring(1, .max).range, NSRange(location: 1, length: 4))
        for location in [-1, .min, 5, NSNotFound] { XCTAssertNil(substring(location, 1).text) }
        XCTAssertNil(substring(0, 0).text)
        XCTAssertNil(substring(0, -3).text)
    }

    func testMarkedTextWithOddSelections() {
        openFind("")
        for (location, length, expected) in [(2, 1, 2..<3), (5, 0, 5..<5), (9, 4, 5..<5), (2, .max, 2..<5), (-1, 0, 0..<0), (.min, .max, 0..<5), (3, -2, 3..<3), (NSNotFound, 0, 5..<5)] {
            view.setMarkedText("nihao", selectedRange: NSRange(location: location, length: length), replacementRange: nowhere)
            XCTAssertEqual(view.selectedRange(), NSRange(expected), "\(location), \(length)")
            XCTAssertEqual(view.markedRange(), NSRange(location: 0, length: 5))
        }
    }

    func testReplacingTextThatIsAlreadyThere() {
        openFind("hello world")
        view.insertText("WORLD", replacementRange: NSRange(location: 6, length: 5))
        XCTAssertEqual(fieldText, "hello WORLD")

        // 再变换：先拿回来当正在组的字，再上屏
        view.setMarkedText("你", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 5))
        XCTAssertEqual(view.markedRange(), NSRange(location: 0, length: 1))
        view.setMarkedText("你好", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 0, length: 1))
        view.insertText("你好", replacementRange: nowhere)
        XCTAssertEqual(fieldText, "你好 WORLD")

        view.insertText("！", replacementRange: NSRange(location: 100, length: 5))
        XCTAssertEqual(fieldText, "你好 WORLD！")
    }

    /// 送来空的 = 删掉那一段
    func testDeletingTextThatIsAlreadyThere() {
        openFind("hello world")
        view.insertText("", replacementRange: NSRange(location: 5, length: 6))
        XCTAssertEqual(fieldText, "hello")
        XCTAssertEqual(view.selectedRange(), NSRange(location: 5, length: 0))
        XCTAssertTrue(surface.perform(editingCommand: "undo:"))
        XCTAssertEqual(fieldText, "hello world")

        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: 0, length: 6))
        XCTAssertEqual(fieldText, "world")
        XCTAssertFalse(view.hasMarkedText())

        // 没有指明哪一段、或者那一段是空的，就什么也不删
        surface.perform(.selectAll)
        view.insertText("", replacementRange: nowhere)
        view.insertText("", replacementRange: NSRange(location: 2, length: 0))
        view.insertText("", replacementRange: NSRange(location: 9, length: 3))
        XCTAssertEqual(fieldText, "world")
    }
}
