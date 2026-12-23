import XCTest
@testable import TerminalHost

final class ShellEnvironmentTests: XCTestCase {
    private func environment(_ inherited: [(String, String)]) -> ShellEnvironment {
        ShellEnvironment(inherited: inherited.map { .init($0.0, $0.1) }, homeDirectory: "/Users/me", userName: "me", appVersion: "1.0.0")
    }

    /// 内容和顺序都和原版一样
    func testMatchesOriginal() {
        compare(Fixtures.node.environment) { row in
            let actual = environment(row.inherited.map { ($0[0], $0[1]) }).variables.map { [$0.name, $0.value] }
            return actual == row.result ? nil : "\(row.inherited)\n  → \(actual)\n  应为 \(row.result)"
        }
    }

    func testXcodeVariablesAreRemovedOnlyUnderXcode() {
        let injected = [("DYLD_LIBRARY_PATH", "/x"), ("OS_ACTIVITY_DT_MODE", "YES"), ("NSUnbufferedIO", "YES"), ("EDITOR", "vi")]
        let underXcode = environment([("__XCODE_BUILT_PRODUCTS_DIR_PATHS", "/x")] + injected)
        for name in ["__XCODE_BUILT_PRODUCTS_DIR_PATHS", "DYLD_LIBRARY_PATH", "OS_ACTIVITY_DT_MODE", "NSUnbufferedIO"] { XCTAssertNil(underXcode[name], name) }
        XCTAssertEqual(underXcode["EDITOR"], "vi")
        for (name, value) in injected { XCTAssertEqual(environment(injected)[name], value, "用户自己设的，原版照传") }
    }

    /// $HOME 是空串时 shell 从当前目录开始，PWD 写的也是那里（node-pty 同）
    func testEmptyHomeDirectory() {
        let environment = ShellEnvironment(inherited: [.init("PWD", "/elsewhere")], homeDirectory: "", userName: "me", appVersion: "1.0.0")
        XCTAssertEqual(environment["HOME"], "")
        XCTAssertEqual(environment["PWD"], FileManager.default.currentDirectoryPath)
    }

    func testProcessVariables() {
        setenv("STERM_TEST_VARIABLE", "a=b 中", 1)
        defer { unsetenv("STERM_TEST_VARIABLE") }
        XCTAssertEqual(ShellEnvironment.processVariables().filter { $0.name == "STERM_TEST_VARIABLE" }, [.init("STERM_TEST_VARIABLE", "a=b 中")])
    }

    /// 值以组合字符开头，会和等号并成一个 Character；名字只差在合成方式上的两个变量，在 String 里算相等
    func testProcessVariablesAreSplitByCodePoint() {
        let variables = [("STERM_TEST_COMBINING", "\u{301}a"), ("STERM_TEST_SKIN", "\u{1F3FD}"), ("STERM_TEST_\u{E9}", "1"), ("STERM_TEST_e\u{301}", "2")]
        for (name, value) in variables { setenv(name, value, 1) }
        defer { for (name, _) in variables { unsetenv(name) } }
        let found = ShellEnvironment.processVariables().filter { $0.name.hasPrefix("STERM_TEST_") }
        XCTAssertEqual(Set(found.map { Array("\($0.name)=\($0.value)".utf8) }), Set(variables.map { Array("\($0.0)=\($0.1)".utf8) }))
    }

    // MARK: shell 和用户

    func testLoginShell() {
        XCTAssertEqual(LoginShell.resolve("/bin/bash"), "/bin/bash")
        XCTAssertEqual(LoginShell.resolve(nil), "/bin/zsh")
        XCTAssertEqual(LoginShell.resolve(""), "/bin/zsh")
        XCTAssertEqual(LoginShell.resolve("/nonexistent"), "/bin/sh")
    }

    /// 先看 $HOME（空串也算数），没设才查系统的用户库
    func testHomeDirectory() {
        let original = getenv("HOME").map { String(cString: $0) }
        defer { if let original { setenv("HOME", original, 1) } else { unsetenv("HOME") } }
        setenv("HOME", "/somewhere", 1)
        XCTAssertEqual(HostUser.homeDirectory, "/somewhere")
        setenv("HOME", "", 1)
        XCTAssertEqual(HostUser.homeDirectory, "")
        unsetenv("HOME")
        XCTAssertEqual(HostUser.homeDirectory, String(cString: getpwuid(getuid()).pointee.pw_dir))
    }
}
