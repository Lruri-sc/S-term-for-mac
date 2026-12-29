import XCTest
@testable import TerminalHost

final class FileLookupTests: XCTestCase {
    func testFindsTheFirstExistingFile() {
        let files = FileLookup()
        XCTAssertEqual(files.firstExisting(["no-such-file", "etc/hosts", "etc"], in: "/"), 1)
        XCTAssertEqual(files.firstExisting(["/no-such-file", "/etc"], in: nil), 1)
        XCTAssertEqual(files.firstExisting(["~/no-such-file", "~"], in: nil), 1)
        XCTAssertNil(files.firstExisting(["etc/hosts"], in: nil), "不知道在哪个目录")
        XCTAssertNil(files.firstExisting(["etc/hosts"], in: "/no-such-directory"))
        XCTAssertNil(files.firstExisting([], in: "/"))
    }

    func testAbsolutePaths() {
        XCTAssertEqual(FileLookup.absolute("/a", in: "/b"), "/a")
        XCTAssertEqual(FileLookup.absolute("a", in: "/b"), "/b/a")
        XCTAssertEqual(FileLookup.absolute("~/a", in: "/b"), HostUser.homeDirectory + "/a")
        XCTAssertEqual(FileLookup.absolute("~a", in: "/b"), "/b/~a")
        XCTAssertNil(FileLookup.absolute("a", in: nil))
    }
}
