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
            let escaped = ShellPath.escaped(row.text(0)!, bracketed: true)
            return escaped == row.text(1)! ? nil : readable(escaped)
        }
    }

    func testShellPathEscaping() {
        for bracketed in [true, false] {
            XCTAssertEqual(ShellPath.escaped(utf16("/a/b-c_d.txt"), bracketed: bracketed), utf16("/a/b-c_d.txt"))
            XCTAssertEqual(ShellPath.escaped(utf16("/a b/$x;y"), bracketed: bracketed), utf16("/a\\ b/\\$x\\;y"))
        }
        XCTAssertEqual(ShellPath.escaped(utf16("/a\nb/it's"), bracketed: true), utf16("'/a\nb/it'\\''s'"))
    }

    /// shell 没开括号粘贴时，文件名里的控制字符等于按键：Ctrl+U 加回车就能执行命令
    func testControlCharactersInFileNamesAreNotTyped() {
        XCTAssertEqual(ShellPath.escaped(utf16("/a\u{15}touch x\r"), bracketed: false), utf16("$'/a\\025touch x\\015'"))
        XCTAssertEqual(ShellPath.escaped(utf16("/it's\\\t12 你\u{7F}"), bracketed: false), utf16("$'/it\\'s\\\\\\01112 你\\177'"))
        XCTAssertEqual(ShellPath.commandLineText(forDroppedPaths: [utf16("/a\u{3}"), utf16("/b c")], bracketed: false), utf16("$'/a\\003' /b\\ c "))
    }

    func testDroppedFilesBecomeOneCommandLineFragment() {
        XCTAssertEqual(ShellPath.commandLineText(forDroppedPaths: [utf16("/x/drop 测试 (1).txt"), utf16("/x/it's&plain.txt")], bracketed: true),
                       utf16("/x/drop\\ 测试\\ \\(1\\).txt /x/it\\'s\\&plain.txt "))
        XCTAssertEqual(ShellPath.commandLineText(forDroppedPaths: [[], utf16("/a b")], bracketed: true), utf16("/a\\ b "))
        XCTAssertNil(ShellPath.commandLineText(forDroppedPaths: [], bracketed: true))
        XCTAssertNil(ShellPath.commandLineText(forDroppedPaths: [[], []], bracketed: true), "没有可用的路径，改用拖进来的文字")
    }

    // MARK: 窗口标题

    func testWindowTitleMatchesOriginal() throws {
        try compare(with: "title") { row in
            let title = WindowTitle.cleaned(row.text(0)!) ?? WindowTitle.fallback
            return Array(title.utf16) == row.text(1)! ? nil : title
        }
    }

    func testWindowTitleDescribesWhatIsRunning() {
        func title(_ directory: String?, running program: String? = nil) -> String { WindowTitle.describing(program: program, in: directory, home: "/Users/me") }
        XCTAssertEqual(title("/Users/me"), "~")
        XCTAssertEqual(title("/"), "/")
        XCTAssertEqual(title("/usr/local/bin"), "/usr/local/bin")
        XCTAssertEqual(title("/Users/me/code/项目 1", running: "llama-server"), "~/code/项目 1 — llama-server")
        XCTAssertEqual(title("/Users/me/code/app/src", running: "vim"), "…/code/app/src — vim")
        XCTAssertEqual(title("/Users/meow", running: "vim"), "/Users/meow — vim")
        XCTAssertEqual(title(nil, running: "vim"), "vim")
        XCTAssertEqual(title(nil), "S-term")
        XCTAssertEqual(title("/x/a\u{1B}]\n  b"), "/x/a] b", "目录名里什么字符都可能有")
        XCTAssertEqual(title("/" + String(repeating: "长", count: 255)).count, 200)
    }

    /// 1 是登录 shell，别的是它拉起来的程序
    func testProgramsNameTheWindow() {
        var title = WindowTitle()
        func now(_ job: Int32) -> String { title.text(job: job, shell: 1, program: job == 1 ? nil : "p\(job)", directory: "/d", home: "/h") }
        XCTAssertEqual(now(1), "/d")
        XCTAssertEqual(now(2), "/d — p2")

        title.rename(to: "remote \u{01}host")
        XCTAssertEqual(now(2), "remote host")
        XCTAssertEqual(now(1), "/d", "起名字的程序退出了")
        XCTAssertEqual(now(3), "/d — p3")
        XCTAssertEqual(now(2), "remote host", "只是被 Ctrl+Z 停住，又回到前台")

        title.rename(to: "shell's")
        XCTAssertEqual(now(1), "shell's")
        XCTAssertEqual(now(4), "shell's", "shell 起的名字一直留着")
        title.rename(to: "four")
        XCTAssertEqual(now(4), "four")
        XCTAssertEqual(now(1), "/d")

        title.rename(to: "again")
        title.rename(to: " \u{07}\u{9B} ")
        XCTAssertEqual(now(4), "/d — p4", "空名字是不要了")
    }
}
