import UniformTypeIdentifiers
import XCTest
@testable import AppShell

final class FileOpenerTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FileOpenerTests-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    /// 造一个 app，里面只有登记的信息和指定的几个文件
    private func app(_ name: String, identifier: String? = nil, role: String = "Editor", containing files: [String: String] = [:]) throws -> URL {
        let app = folder.appendingPathComponent(name + ".app")
        let info: [String: Any] = ["CFBundleIdentifier": identifier ?? "test." + name, "CFBundlePackageType": "APPL", "CFBundleDocumentTypes": [["CFBundleTypeRole": role]]]
        try write(try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0), to: "\(name).app/Contents/Info.plist")
        for (path, text) in files {
            try write(Data(text.utf8), to: "\(name).app/Contents/\(path)", permissions: 0o755)
        }
        return app
    }

    @discardableResult
    private func write(_ data: Data, to path: String, permissions: Int = 0o644) throws -> String {
        let file = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path)
        return file.path
    }

    // MARK: 用什么打开

    func testTextOpensInEditorsAndNothingRuns() throws {
        let notes = try app("Notes"), code = try app("Code"), browser = try app("Browser", role: "Viewer"), terminal = try app("Terminal", role: "Shell")
        let ide = try app("IDE", identifier: "com.jetbrains.ide"), runner = try app("Runner", role: "Viewer"), viewer = try app("Viewer", role: "Viewer")
        let usual = ["txt": notes, "md": notes, "html": browser, "csv": browser, "webloc": browser, "command": terminal, "toml": terminal, "zz": terminal, "py": runner,
                     "json": ide, "ts": viewer, "png": viewer, "pdf": viewer, "docx": viewer, "mobileconfig": runner, "log": runner, "pkg": runner, "jar": runner]
        var opener = FileOpener()
        opener.applications.opening = { usual[$0.pathExtension] }
        opener.applications.openingType = { $0 == .sourceCode ? code : notes }
        opener.applications.allOpeningType = { _ in [notes, code, browser, terminal] }

        let text = Data("#!/bin/sh\nrm -rf 中文\n".utf8), binary = Data([0xCF, 0xFA, 0xED, 0xFE, 0, 0, 0, 1])
        for (name, data, plain, atLine) in [
            ("a.txt", text, .open(app: notes), .open(app: notes)), ("a.html", text, .open(app: browser), .open(app: code)), ("a.csv", text, .open(app: browser), .open(app: code)),
            ("a.json", text, .open(app: ide), .open(app: ide)), ("empty.txt", Data(), .open(app: notes), .open(app: notes)),
            // 默认是拿去跑的、装的、跳去网站的，都换成编辑器
            ("a.command", text, .open(app: code), .open(app: code)), ("a.py", text, .open(app: code), .open(app: code)), ("run", text, .open(app: code), .open(app: code)),
            ("a.zz", text, .open(app: code), .open(app: code)), ("a.webloc", text, .open(app: code), .open(app: code)),
            ("a.mobileconfig", text, .open(app: notes), .open(app: code)), ("a.log", text, .open(app: notes), .open(app: code)),
            // 是视频还是代码，看内容
            ("a.ts", text, .open(app: code), .open(app: code)), ("b.ts", binary, .open(app: viewer), .open(app: viewer)),
            ("a.png", binary, .open(app: viewer), .open(app: viewer)), ("a.pdf", Data("%PDF-1.4".utf8), .open(app: viewer), .open(app: viewer)), ("a.docx", binary, .open(app: viewer), .open(app: viewer)),
            ("tool", binary, .reveal, .reveal), ("a.pkg", binary, .reveal, .reveal), ("a.jar", binary, .reveal, .reveal), ("fake.command", binary, .reveal, .reveal)
        ] as [(String, Data, FileOpener.Action, FileOpener.Action)] {
            let file = try XCTUnwrap(FileOpener.File(write(data, to: name, permissions: 0o755)))
            XCTAssertEqual(opener.action(for: file, hasLine: false), plain, name)
            XCTAssertEqual(opener.action(for: file, hasLine: true), atLine, name + "，带行号")
        }

        XCTAssertEqual(opener.action(for: try XCTUnwrap(.init(folder.path)), hasLine: false), .browse)
        XCTAssertEqual(opener.action(for: try XCTUnwrap(.init("/etc")), hasLine: false), .browse, "指向文件夹的软链接")
        for name in ["Notes.app", "a.xcodeproj", "a.playground", "a.workflow"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
            XCTAssertEqual(opener.action(for: try XCTUnwrap(.init(folder.path + "/" + name)), hasLine: false), .reveal, name)
        }
        XCTAssertNil(FileOpener.File(folder.path + "/gone.txt"))

        // 名字像图片的软链接，指向的是脚本
        try FileManager.default.createSymbolicLink(atPath: folder.path + "/link.png", withDestinationPath: folder.path + "/a.command")
        let link = try XCTUnwrap(FileOpener.File(folder.path + "/link.png"))
        XCTAssertEqual(link.url.lastPathComponent, "a.command")
        XCTAssertEqual(opener.action(for: link, hasLine: false), .open(app: code))
    }

    /// 命名管道读一下就会一直等下去
    func testPipesAreNotRead() throws {
        XCTAssertEqual(mkfifo(folder.path + "/pipe.txt", 0o644), 0)
        XCTAssertEqual(FileOpener().action(for: try XCTUnwrap(.init(folder.path + "/pipe.txt")), hasLine: false), .reveal)
    }

    func testTextIsRecognizedByContent() throws {
        let long = Data(String(repeating: "中", count: 5000).utf8)          // 8192 不是 3 的倍数，读到的末尾是半个字
        for (name, data, isText) in [("a", long, true), ("b", Data([0xD6, 0xD0, 0xCE, 0xC4]), false), ("b.txt", Data([0xD6, 0xD0, 0xCE, 0xC4]), true), ("c.txt", Data([0x61, 0, 0x62]), false)] {
            XCTAssertEqual(try XCTUnwrap(FileOpener.File(write(data, to: name))).kind == .text, isText, name)
        }
    }

    // MARK: 跳到某一行

    func testLineJumps() throws {
        let product = #"{"nameShort": "Code", "applicationName": "codium"}"#
        for (name, identifier, files, expected, withoutColumn) in [
            ("Xcode", "com.apple.dt.Xcode", ["Developer/usr/bin/xed": ""], ["Developer/usr/bin/xed", "--line", "12", "/a b.c"], ["Developer/usr/bin/xed", "--line", "12", "/a b.c"]),
            ("Codium", "test.codium", ["Resources/app/product.json": product, "Resources/app/bin/codium": ""], ["Resources/app/bin/codium", "--goto", "/a b.c:12:5"], ["Resources/app/bin/codium", "--goto", "/a b.c:12"]),
            ("Zed", "dev.zed.Zed", ["MacOS/cli": ""], ["MacOS/cli", "/a b.c:12:5"], ["MacOS/cli", "/a b.c:12"]),
            ("Sublime", "com.sublimetext.4", ["SharedSupport/bin/subl": ""], ["SharedSupport/bin/subl", "/a b.c:12:5"], ["SharedSupport/bin/subl", "/a b.c:12"])
        ] as [(String, String, [String: String], [String], [String])] {
            let app = try app(name, identifier: identifier, containing: files)
            for (column, command) in [(5, expected), (nil, withoutColumn)] {
                let tool = app.appendingPathComponent("Contents/" + command[0])
                XCTAssertEqual(LineJump(app: app, path: "/a b.c", line: 12, column: column), .tool(tool, Array(command.dropFirst())), name)
            }
        }
        let ide = try app("IDE", identifier: "com.jetbrains.intellij")
        XCTAssertEqual(LineJump(app: ide, path: "/a b.c", line: 12, column: 5), .launch(["--line", "12", "--column", "5", "/a b.c"]))
        XCTAssertNil(LineJump(app: ide, path: "/a b.c", line: 0, column: nil))
        XCTAssertNil(LineJump(app: try app("Notes"), path: "/a", line: 1, column: nil))
        XCTAssertNil(LineJump(app: try app("Old", identifier: "com.apple.dt.Xcode"), path: "/a", line: 1, column: nil), "里面没有这个工具")
    }
}
