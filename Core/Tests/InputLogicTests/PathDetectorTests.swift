import XCTest
@testable import InputLogic

final class PathDetectorTests: XCTestCase {
    /// `text` 里用 «» 括出来的那一段，从头到尾点哪儿都该得到 `path`；外面的字点了不该是它。`files`：磁盘上有的
    private func assertFinds(_ text: String, _ path: String?, _ line: Int? = nil, _ column: Int? = nil, files: [String]? = nil, file: StaticString = #filePath, at row: UInt = #line) {
        let marked = utf16(text), units = marked.filter { $0 != 0xAB && $0 != 0xBB }
        let range = marked.firstIndex(of: 0xAB).flatMap { start in marked.firstIndex(of: 0xBB).map { start..<$0 - 1 } } ?? 0..<0
        let existing = Set(files ?? [path].compactMap { $0 })
        for index in units.indices {
            let found = PathDetector.candidates(at: index, in: units).first { existing.contains($0.file.path) }
            let expected = range.contains(index) ? path.map { PathDetector.Candidate(file: FileReference(path: $0, line: line, column: column), range: range) } : nil
            if range.contains(index) || files == nil { XCTAssertEqual(found, expected, "第 \(index) 个字符", file: file, line: row) }
        }
    }

    func testCompilerMessages() {
        assertFinds("«Sources/App/main.swift:12:5»: error: cannot find 'x' in scope", "Sources/App/main.swift", 12, 5)
        assertFinds("«/Users/me/S-term for mac/Core/a.swift:3»: warning: unused", "/Users/me/S-term for mac/Core/a.swift", 3)
        assertFinds("«src/a.ts(12,5)»: error TS2304: Cannot find name", "src/a.ts", 12, 5)
        assertFinds("  --> «src/main.rs:7:9»", "src/main.rs", 7, 9)
        assertFinds("  File \"«/tmp/my script.py»\", line 12, in <module>", "/tmp/my script.py", 12)
        assertFinds("    at Object.<anonymous> («/srv/app/index.js:3:7»)", "/srv/app/index.js", 3, 7)
        assertFinds("    at «file:///srv/my%20app/index.mjs:3:7»", "/srv/my app/index.mjs", 3, 7)
        assertFinds("«src/a.c:12»:int main() {", "src/a.c", 12)
        assertFinds("«a.c:12»:34bottles", "a.c", 12)
        assertFinds("改在 «src/a.ts:12-20»，看一下", "src/a.ts", 12)
        assertFinds("[a.md](«docs/a.md#L42»)", "docs/a.md", 42)
    }

    func testListingsAndDiffs() {
        assertFinds("a.txt   «b c.txt»   d", "b c.txt")
        assertFinds("-rw-r--r--  1 me  staff  1234 Dec 29 02:50 «My File.txt»", "My File.txt")
        assertFinds("│   ├── «main.swift»", "main.swift")
        assertFinds("│ «src/main.swift» │", "src/main.swift")
        assertFinds("+++ «b/src/x y.c»", "src/x y.c")
        assertFinds(" «src/main.swift» | 12 ++--", "src/main.swift")
        assertFinds("bin/  «run»*  link@", "run")
        assertFinds("\u{E0B0}«~/project/S-term for mac»\u{E0B0} main", "~/project/S-term for mac")
    }

    func testPathsInSentences() {
        assertFinds("See «src/main.swift».", "src/main.swift")
        assertFinds("Done with «src/main.swift»...", "src/main.swift")
        assertFinds("Edit `«src/main.swift»`, then run it", "src/main.swift")
        assertFinds("我改了«src/main.swift»里的一行", "src/main.swift")
        assertFinds("打开“«报告 (终稿).docx»”。", "报告 (终稿).docx")
        assertFinds("改好了：«README.md»。", "README.md")
        assertFinds("@«src/main.swift» --config=x", "src/main.swift")
        assertFinds("vim «/tmp/drop\\ 测试\\ \\(1\\).txt»", "/tmp/drop 测试 (1).txt")
    }

    /// 几种断法都有对应的文件时，取长的；原样就有的，不去猜别的写法
    func testLongestNameWins() {
        assertFinds("«a b.txt»", "a b.txt", files: ["a", "b.txt", "a b.txt"])
        assertFinds("«main.swift:12»", "main.swift:12", files: ["main.swift", "main.swift:12"])
        assertFinds("«a/x.c»", "a/x.c", files: ["x.c", "a/x.c"])
    }

    func testNothingToFind() {
        for text in ["/ .. -- . ~ ||", "  ", "\"\""] {
            for index in utf16(text).indices { XCTAssertEqual(PathDetector.candidates(at: index, in: utf16(text)), [], text) }
        }
        XCTAssertEqual(PathDetector.candidates(at: 3, in: utf16("abc")), [])
    }

    /// 指针每动一下都要认一遍，行再长、标点再多也得很快
    func testLongLines() {
        for text in [String(repeating: "a, ", count: 100_000), String(repeating: "(", count: 100_000) + "a", String(repeating: ".", count: 100_000), String(repeating: "a", count: 100_000)] {
            let units = utf16(text), start = Date()
            for index in stride(from: 0, to: units.count, by: 5000) { XCTAssertLessThan(PathDetector.candidates(at: index, in: units).count, 2000) }
            XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        }
    }

    func testFileURLs() {
        XCTAssertEqual(FileURL.path(of: "file:///a/b%20c%23.txt?x#y"), "/a/b c#.txt")
        XCTAssertEqual(FileURL.path(of: "FILE://LocalHost/测试.txt"), "/测试.txt")
        XCTAssertEqual(FileURL.path(of: "file:///100%.txt"), "/100%.txt")
        var name = [CChar](repeating: 0, count: 300)
        gethostname(&name, 299)
        XCTAssertEqual(FileURL.path(of: "file://\(String(cString: name))/a"), "/a")
        for url in ["file://elsewhere.example.com/etc/hosts", "https://a/b", "file://", "file://localhost", "/a"] { XCTAssertNil(FileURL.path(of: url), url) }
    }
}
