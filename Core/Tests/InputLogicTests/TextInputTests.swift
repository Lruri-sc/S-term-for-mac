import XCTest
@testable import InputLogic

/// 进出终端的几种文字：粘贴、直接上屏的文字、拖进来的文件路径、窗口标题
final class TextInputTests: XCTestCase {
    // MARK: 粘贴

    func testPasteMatchesOriginal() throws {
        try compare(with: "paste") { row in
            let sent = PasteText.encoded(row.text(0)!, bracketed: row.flag(1))
            return sent == row.text(2) ? nil : readable(sent)
        }
    }

    func testPasteTurnsNewlinesIntoReturns() {
        XCTAssertEqual(PasteText.encoded(utf16("x\ny\r\nz"), bracketed: false), utf16("x\ry\rz"))
        XCTAssertEqual(PasteText.encoded(utf16("yo\n"), bracketed: false), utf16("yo\r"))
        XCTAssertNil(PasteText.encoded([], bracketed: true))
    }

    func testBracketedPasteCannotBeEndedByItsContent() {
        XCTAssertEqual(PasteText.encoded(utf16("hi\n"), bracketed: true), utf16("\u{1B}[200~hi\r\u{1B}[201~"))
        XCTAssertEqual(PasteText.encoded(utf16("ab\u{1B}[201~cd\u{03}ef\nsecond"), bracketed: true), utf16("\u{1B}[200~ab[201~cdef\rsecond\u{1B}[201~"))
    }

    // MARK: 直接上屏的文字

    func testInputFieldTextMatchesOriginal() throws {
        try compare(with: "inputfieldtext") { row in
            let text = InputFieldText.flattened(row.text(0)!)
            return text == row.text(1) ? nil : readable(text)
        }
    }

    // MARK: 拖进来的文件

    func testShellPathMatchesOriginal() throws {
        try compare(with: "shellpath") { row in
            let escaped = ShellPath.escaped(row.text(0)!)
            return escaped == row.text(1)! ? nil : readable(escaped)
        }
    }

    func testShellPathEscaping() {
        XCTAssertEqual(ShellPath.escaped(utf16("/a/b-c_d.txt")), utf16("/a/b-c_d.txt"))
        XCTAssertEqual(ShellPath.escaped(utf16("/a b/$x;y")), utf16("/a\\ b/\\$x\\;y"))
        XCTAssertEqual(ShellPath.escaped(utf16("/a\nb/it's")), utf16("'/a\nb/it'\\''s'"))
    }

    func testDroppedFilesBecomeOneCommandLineFragment() {
        XCTAssertEqual(ShellPath.commandLineText(forDroppedPaths: [utf16("/x/drop 测试 (1).txt"), utf16("/x/it's&plain.txt")]),
                       utf16("/x/drop\\ 测试\\ \\(1\\).txt /x/it\\'s\\&plain.txt "))
        XCTAssertEqual(ShellPath.commandLineText(forDroppedPaths: [[], utf16("/a b")]), utf16("/a\\ b "))
        XCTAssertNil(ShellPath.commandLineText(forDroppedPaths: []))
        XCTAssertNil(ShellPath.commandLineText(forDroppedPaths: [[], []]), "没有可用的路径，改用拖进来的文字")
    }

    // MARK: 窗口标题

    func testWindowTitleMatchesOriginal() throws {
        try compare(with: "title") { row in
            let title = WindowTitle.displayed(for: row.text(0)!)
            return Array(title.utf16) == row.text(1)! ? nil : title
        }
    }

    func testWindowTitle() {
        XCTAssertEqual(WindowTitle.displayed(for: utf16("my title \u{01}here")), "my title here")
        XCTAssertEqual(WindowTitle.displayed(for: []), "S-term")
        XCTAssertEqual(WindowTitle.displayed(for: utf16(" \u{07}\u{9B} ")), "S-term")
    }
}
