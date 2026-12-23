import XCTest

/// 测试用的临时 $HOME，用 `XCTestCase.temporaryHome()` 建
final class TemporaryHome {
    /// 一张 1×1 的图
    static let picture = "GIF89a\u{1}\0\u{1}\0\0\0\0,\0\0\0\0\u{1}\0\u{1}\0\0\u{2}\u{2}L\u{1}\0;"

    let path: String

    fileprivate init() {
        path = FileManager.default.temporaryDirectory.appendingPathComponent("sterm-tests-\(UUID().uuidString)").path
        try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    func write(_ text: String, to relativePath: String) { write(Data(text.utf8), to: relativePath) }

    func write(_ data: Data, to relativePath: String) {
        let url = URL(fileURLWithPath: path).appendingPathComponent(relativePath)
        try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! data.write(to: url)
    }

    func read(_ relativePath: String) -> String? {
        FileManager.default.contents(atPath: path + "/" + relativePath).map { String(decoding: $0, as: UTF8.self) }
    }

    /// 写一个可执行的脚本，返回它的路径
    func script(_ text: String) -> String {
        write("#!/bin/sh\n" + text, to: "script")
        chmod(path + "/script", 0o755)
        return path + "/script"
    }
}

extension XCTestCase {
    /// 建一个临时 $HOME，这个测试结束时删掉。放在属性里要写成 lazy。
    /// 不能靠 deinit 去删：XCTest 到进程退出都留着测试对象，它们的属性等不到释放
    func temporaryHome() -> TemporaryHome {
        let home = TemporaryHome()
        addTeardownBlock { [path = home.path] in try? FileManager.default.removeItem(atPath: path) }
        return home
    }

    /// 转主线程的 run loop，直到条件成立；超时返回 false
    @discardableResult
    func wait(upTo seconds: Double = 10, until condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while !condition() {
            guard Date() < deadline else { return false }
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
        }
        return true
    }

    /// 逐条比对。mismatch 返回哪里不对，nil 表示一致。只列前几条，免得刷屏；
    /// 每条单独报，因为 `swift test` 转发输出时会把太长的中文消息整段丢掉。
    func compare<Row>(_ rows: [Row], file: StaticString = #filePath, line: UInt = #line, mismatch: (Row) throws -> String?) rethrows {
        XCTAssertFalse(rows.isEmpty, "期望表是空的", file: file, line: line)
        let mismatches = try rows.compactMap(mismatch)
        guard !mismatches.isEmpty else { return }
        XCTFail("\(rows.count) 条里有 \(mismatches.count) 条不一致", file: file, line: line)
        for example in mismatches.prefix(5) { XCTFail(example, file: file, line: line) }
    }
}

func text(_ codePoints: [UInt32]) -> String {
    var result = String.UnicodeScalarView()
    result.append(contentsOf: codePoints.map { Unicode.Scalar($0)! })
    return String(result)
}
