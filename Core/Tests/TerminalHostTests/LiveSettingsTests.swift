import Combine
import XCTest
@testable import TerminalHost

/// 配置文件一改，正在用的配置跟着变
final class LiveSettingsTests: XCTestCase {
    private lazy var home = temporaryHome()
    private lazy var live: LiveSettings! = LiveSettings(homeDirectory: home.path)
    private let file = "chloe-term/config.txt"
    private var published = 0
    private var subscription: AnyCancellable?

    /// 盯着文件要占描述符，不停掉的话会搅乱后面数描述符的测试
    override func tearDown() { (subscription, live) = (nil, nil) }

    private var path: String { home.path + "/" + file }
    private var size: String { live.state.settings.fontSize }

    private func start(_ text: String = "{\"fontSize\": \"10px\"}") {
        home.write(text, to: file)
        live.refresh()
        subscription = live.$state.dropFirst().sink { [unowned self] _ in published += 1 }
    }

    /// 等通知来。每一步都换一个新的字号，等到的一定是这一步的
    private func assertBecomes(_ size: String, _ step: String, line: UInt = #line) {
        wait(upTo: 5) { self.size == size }
        XCTAssertEqual(self.size, size, step, line: line)
    }

    private func text(_ size: String) -> String { "{\"fontSize\": \"\(size)\"}" }

    /// 没有动静的时候也得等一等才敢说没有
    private func waitForNothing() { wait(upTo: 0.8) { false } }

    /// 用系统调用改文件，和编辑器做的一样
    private func writeInPlace(_ text: String, to path: String) {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        XCTAssertEqual(write(descriptor, text, text.utf8.count), text.utf8.count)
        close(descriptor)
    }

    private func replace(_ path: String, with text: String) {
        writeInPlace(text, to: path + ".new")
        XCTAssertEqual(rename(path + ".new", path), 0)
    }

    // MARK: 各种存盘的办法

    func testEditorsSaveInDifferentWays() {
        start()
        XCTAssertEqual(size, "10px")
        writeInPlace(text("11px"), to: path)
        assertBecomes("11px", "直接写")
        replace(path, with: text("12px"))
        assertBecomes("12px", "写一个新文件换上去")
        writeInPlace(text("13px"), to: path)
        assertBecomes("13px", "换过之后再直接写")
        rename(path, path + "~")
        writeInPlace(text("14px"), to: path)
        unlink(path + "~")
        assertBecomes("14px", "先把旧的挪走")
        writeInPlace("", to: path)
        usleep(50_000)
        writeInPlace(text("15px"), to: path)
        assertBecomes("15px", "先清空，过一会儿才写")
        XCTAssertEqual(live.state.mistakes, [])
    }

    func testDeletedFile() {
        start()
        unlink(path)
        waitForNothing()
        XCTAssertEqual(size, "10px", "文件没了，接着用原来的")
        XCTAssertNil(home.read(file), "不能自己又建一个出来")
        writeInPlace(text("11px"), to: path)
        assertBecomes("11px", "又有了")

        try? FileManager.default.removeItem(atPath: home.path + "/chloe-term")
        waitForNothing()
        XCTAssertEqual(size, "11px")
        home.write(text("12px"), to: file)
        assertBecomes("12px", "整个目录重建过")
        unlink(path)
        live.refresh()
        XCTAssertEqual(live.state.settings, Settings(), "开新窗口时没有配置文件，会写一份默认的")
        XCTAssertEqual(home.read(file), Settings.defaultFileContents)
    }

    /// 配置放在别处，这里只是个软链接
    func testSymbolicLink() {
        home.write(text("10px"), to: "dotfiles/one.txt")
        home.write(text("20px"), to: "dotfiles/two.txt")
        mkdir(home.path + "/chloe-term", 0o755)
        symlink(home.path + "/dotfiles/one.txt", path)
        live.refresh()
        XCTAssertEqual(size, "10px")
        writeInPlace(text("11px"), to: path)
        assertBecomes("11px", "从链接写")
        replace(home.path + "/dotfiles/one.txt", with: text("12px"))
        assertBecomes("12px", "在原来的地方换一个新文件")
        rename(home.path + "/dotfiles/one.txt", home.path + "/dotfiles/old.txt")
        waitForNothing()
        XCTAssertEqual(size, "12px")
        writeInPlace(text("13px"), to: home.path + "/dotfiles/one.txt")
        assertBecomes("13px", "原来的地方空了一阵子")

        symlink(home.path + "/dotfiles/two.txt", path + ".new")
        rename(path + ".new", path)
        assertBecomes("20px", "链接改指别处")
        writeInPlace(text("21px"), to: home.path + "/dotfiles/two.txt")
        assertBecomes("21px", "之后盯着新的那个")
    }

    /// 只有配置真的变了才通知窗口
    func testUnrelatedChanges() {
        start()
        home.write("x", to: "chloe-term/notes.txt")
        writeInPlace(text("10px"), to: path)
        writeInPlace(" " + text("10px") + "\n", to: path)
        waitForNothing()
        XCTAssertEqual(published, 0)
    }

    // MARK: 背景图

    private func assertMistakesBecome(_ mistakes: [String], line: UInt = #line) {
        wait(upTo: 5) { self.live.state.mistakes == mistakes }
        XCTAssertEqual(live.state.mistakes, mistakes, line: line)
    }

    /// 背景图后来才放进去，放了两次才放对
    func testImageArrivesLater() {
        start("{\"backgroundImage\": \"bg.png\"}")
        XCTAssertEqual(live.state.mistakes, ["backgroundImage not found: ~/chloe-term/bg.png"])
        home.write("not a picture", to: "chloe-term/bg.png")
        assertMistakesBecome(["backgroundImage can't be opened: ~/chloe-term/bg.png"])
        XCTAssertNil(live.state.settings.backgroundImage)
        home.write(TemporaryHome.picture, to: "chloe-term/bg.png")
        assertMistakesBecome([])
        XCTAssertEqual(live.state.settings.backgroundImage, home.path + "/chloe-term/bg.png")
    }

    func testImagesThatCannotBeOpened() {
        home.write("", to: "chloe-term/empty.svg")
        home.write("<svg/>", to: "chloe-term/good.svg")
        home.write(TemporaryHome.picture, to: "locked.png")
        chmod(home.path + "/locked.png", 0)
        start()
        for (image, path) in [("config.txt", "~/chloe-term/config.txt"), ("..", home.path), ("../chloe-term", "~/chloe-term"), ("empty.svg", "~/chloe-term/empty.svg"), ("../locked.png", "~/locked.png")] {
            home.write("{\"backgroundImage\": \"\(image)\", \"fontSize\": 1}", to: file)
            assertMistakesBecome(["fontSize must look like \"22px\"", "backgroundImage can't be opened: \(path)"])
        }
        home.write("{\"backgroundImage\": \"good.svg\"}", to: file)
        assertMistakesBecome([])
        waitForNothing()
        XCTAssertEqual(live.state.mistakes, [])
        XCTAssertEqual(live.state.settings.backgroundImage, home.path + "/chloe-term/good.svg")
    }

    /// 图还是那张坏的，改别的配置、点掉提示、写坏整份再改好，都不能弄丢或者乱报
    func testBrokenImageAlongsideOtherChanges() {
        let mistake = "backgroundImage can't be opened: ~/chloe-term/bg.png"
        home.write("x", to: "chloe-term/bg.png")
        start("{\"backgroundImage\": \"bg.png\", \"fontSize\": \"10px\"}")
        assertMistakesBecome([mistake])
        writeInPlace("{\"backgroundImage\": \"bg.png\", \"fontSize\": \"11px\"}", to: path)
        assertBecomes("11px", "改别的")
        XCTAssertEqual(live.state.mistakes, [mistake], "一直都在，不会闪一下")
        writeInPlace("{", to: path)
        assertMistakesBecome(["line 1: missing \"}\""])
        writeInPlace("{\"backgroundImage\": \"bg.png\"}", to: path)
        assertMistakesBecome([mistake])
        live.dismissMistakes()
        live.refresh()
        waitForNothing()
        XCTAssertEqual(live.state.mistakes, [])
        XCTAssertNil(live.state.settings.backgroundImage)
        home.write(TemporaryHome.picture, to: "chloe-term/bg.png")
        wait(upTo: 5) { self.live.state.settings.backgroundImage != nil }
        XCTAssertNotNil(live.state.settings.backgroundImage, "点掉之后换成好的图，照样换上")
    }

    // MARK: 写错的时候

    func testBrokenFileKeepsTheLastSettings() {
        start()
        writeInPlace("{\"fontSize\": \"11px\"", to: path)
        wait(upTo: 5) { !self.live.state.mistakes.isEmpty }
        XCTAssertEqual(live.state.mistakes, ["line 1: missing \"}\""])
        XCTAssertEqual(size, "10px")
        live.refresh()
        XCTAssertEqual(size, "10px", "这时候新开的窗口也一样")
        writeInPlace("{\"fontSize\": 11, \"scrollback\": 5}", to: path)
        wait(upTo: 5) { self.live.state.settings.scrollback == 5 }
        XCTAssertEqual(live.state.mistakes, ["fontSize must look like \"22px\""])
        XCTAssertEqual(size, Settings().fontSize, "只有写错的那一项用默认值")
        writeInPlace(text("12px"), to: path)
        assertBecomes("12px", "改对了")
        XCTAssertEqual(live.state.mistakes, [])
    }

    func testBrokenFromTheStart() {
        start("{")
        XCTAssertEqual(live.state.settings, Settings())
        XCTAssertEqual(live.state.mistakes, ["line 1: missing \"}\""])
    }

    /// 写错的太多，提示框里只列前几条
    func testNoticeText() {
        func notice(_ count: Int) -> [String] {
            home.write("{" + (0..<count).map { "\"x\($0)\": 1" }.joined(separator: ",") + "}", to: file)
            live.refresh()
            return live.state.notice
        }
        XCTAssertEqual(notice(0), [])
        XCTAssertEqual(notice(1), ["Check ~/chloe-term/config.txt", "unknown setting \"x0\""])
        XCTAssertEqual(notice(6).count, 7)
        XCTAssertEqual(notice(7).suffix(2), ["unknown setting \"x4\"", "and 2 more"])
        XCTAssertEqual(notice(7).count, 7)
    }

    /// 点掉之后不再出来，除非文件又改过、还是不对
    func testDismissing() {
        start("{\"fontSize\": 1}")
        XCTAssertEqual(live.state.mistakes.count, 1)
        live.dismissMistakes()
        XCTAssertEqual(live.state.mistakes, [])
        live.refresh()
        home.write("x", to: "chloe-term/notes.txt")
        waitForNothing()
        XCTAssertEqual(live.state.mistakes, [])
        writeInPlace("{\"fontSize\": 2}", to: path)
        wait(upTo: 5) { !self.live.state.mistakes.isEmpty }
        XCTAssertEqual(live.state.mistakes.count, 1)
    }

    /// 没人用了就不再盯着
    func testReleases() {
        weak var released: LiveSettings?
        autoreleasepool {
            let live = LiveSettings(homeDirectory: home.path)
            live.refresh()
            released = live
        }
        XCTAssertNil(released)
        writeInPlace(text("11px"), to: path)
        waitForNothing()
    }
}
