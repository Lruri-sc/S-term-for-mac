import CICU
import XCTest
@testable import InputLogic

final class FindTests: XCTestCase {
    /// 一串操作：换画面、搜索、上一个 / 下一个、画面变了之后重搜。每步都比命中了哪些、停在哪、计数怎么写。
    func testSessionsMatchOriginal() throws {
        var screen = FakeScreen()
        var find = FindSession()
        try compare(with: "find") { row in
            switch row[0] {
            case "rows":
                screen = FakeScreen()
                find.close()
                return nil
            case "row":
                screen.append(row.text(2)!, signature: row.text(3), isWrapped: row.flag(1))
                return nil
            case "change":
                screen.dropOldest(row.int(1))
                for index in 0..<row.int(2) {
                    let first = 3 + index * 3
                    screen.append(row.text(first + 1)!, signature: row.text(first + 2), isWrapped: row.flag(first))
                }
                return nil
            case "search": find.search(row.text(1)!, in: screen)
            case "refresh": find.refresh(row.text(1)!, in: screen)
            case "step": find.step(FindSession.Direction(rawValue: row.int(1))!)
            default: return "不认识的操作"
            }
            let matches = (find.matches.count <= 60 ? find.matches : [find.matches.first!, find.matches.last!]).map { match in
                "\(screen.rows.firstIndex { $0.identity == match.rowIdentity }!)@\(match.start)=\(describe(match.spans))"
            }
            let actual = [String(find.activeIndex ?? -1), find.counterText, find.isTruncated ? "1" : "0", String(find.matches.count), matches.joined(separator: " ")]
            return actual == (2..<row.count).map { row[$0] } ? nil : actual.joined(separator: "\t")
        }
    }

    /// 带 iu 标志的正则把哪些字符当成同一个：全部码点穷举过，表里是成员多于一个的那些组
    func testCaseFoldingMatchesOriginal() throws {
        var groups: [UInt32: Set<UInt32>] = [:]
        for row in try ExpectedRow.load("casefold") {
            // 系统自带的 Unicode 数据比原版旧时，后来才加进标准的字母没有大小写信息，跳过
            let members = row[0].split(separator: " ").map { UInt32($0, radix: 16)! }.filter { u_charType(Int32($0)) != 0 }
            for member in members { groups[member] = Set(members) }
        }
        XCTAssertGreaterThan(groups.count, 2000)
        for (member, group) in groups {
            let pattern = FindPattern(units(member))!
            for other in group { XCTAssertEqual(pattern.matches(in: units(other)), [0], "\(member) \(other)") }
        }
        // 反过来，不在表里的码点只等于自己。逐个去匹配整张表太慢，这里只看折叠之后变没变。
        for codePoint in UInt32(0)...0x10FFFF where !(0xD800...0xDFFF).contains(codePoint) && groups[codePoint] == nil {
            guard u_foldCase(Int32(codePoint), 0) != Int32(codePoint) else { continue }
            // 原版是 Unicode 17；系统的数据更新时，会多出表里没有的字母
            let age = Unicode.Scalar(codePoint)!.properties.age?.major
            XCTAssertGreaterThan(age ?? .max, 17, "U+\(String(codePoint, radix: 16))")
        }
    }

    // MARK: 原版测试里点名的场景

    func testStepsThroughMatchesAndWrapsAround() {
        let screen = FakeScreen((0..<120).map { "row \($0)" + ($0 % 10 == 7 ? " NEEDLE-7" : "") })
        var find = FindSession()
        find.search(utf16("needle-7"), in: screen)
        XCTAssertEqual(find.counterText, "1/12")
        XCTAssertEqual(find.activeMatch?.rowIdentity, 117, "停在最新的一处")
        find.step(.older)
        XCTAssertEqual(find.counterText, "2/12")
        XCTAssertEqual(find.activeMatch?.rowIdentity, 107)
        for _ in 0..<10 { find.step(.older) }
        XCTAssertEqual(find.counterText, "12/12")
        XCTAssertEqual(find.activeMatch?.rowIdentity, 7)
        find.step(.older)
        XCTAssertEqual(find.activeMatch?.rowIdentity, 117)
        find.step(.newer)
        XCTAssertEqual(find.activeMatch?.rowIdentity, 7)
    }

    func testNoMatches() {
        var find = FindSession()
        find.search(utf16("nothing"), in: FakeScreen(["row 1"]))
        XCTAssertEqual(find.counterText, "0")
        XCTAssertFalse(find.step(.older))
        find.search([], in: FakeScreen(["row 1"]))
        XCTAssertEqual(find.counterText, "")
    }

    func testNewOutputKeepsTheCurrentMatch() {
        var screen = FakeScreen((0...120).map { "row \($0)" })
        var find = FindSession()
        find.search(utf16("row 12"), in: screen)
        XCTAssertEqual(find.matches.map(\.rowIdentity), [12, 120])
        screen.append(utf16("echo row 12"), isWrapped: false)
        screen.dropOldest(3)
        find.refresh(utf16("row 12"), in: screen)
        XCTAssertEqual(find.counterText, "2/3")
        XCTAssertEqual(find.activeMatch?.rowIdentity, 120)
    }

    func testMatchAcrossSoftWrapIsOneMatchWithTwoSpans() {
        var find = FindSession()
        find.search(utf16("windmill"), in: FakeScreen(["wind", "↩mill", "wind", "mill"]))
        XCTAssertEqual(find.matches.map(\.spans), [[RowSpan(row: 0, range: 0..<4), RowSpan(row: 1, range: 0..<4)]], "只跨软折行，不跨真正的换行")
    }

    func testLiteralAndUnicodeQueries() {
        let screen = FakeScreen(["İstanbul TEST .+[]"])
        for (query, start) in [("TEST", 9), ("test", 9), ("İstanbul", 0), (".+[]", 14)] {
            var find = FindSession()
            find.search(utf16(query), in: screen)
            XCTAssertEqual(find.matches.map(\.start), [start], query)
        }
    }

    func testKeepsOnlyTheNewestMatches() {
        var find = FindSession()
        find.search(utf16("a"), in: FakeScreen(Array(repeating: "aaaaaaaaaa", count: 300)))
        XCTAssertEqual(find.counterText, "1/2000+")
        XCTAssertEqual(find.matches.first?.rowIdentity, 100)
        find.search(utf16("aaaaaaaaaa"), in: FakeScreen(Array(repeating: "aaaaaaaaaa", count: 300)))
        XCTAssertEqual(find.counterText, "1/300")
    }

    private func units(_ codePoint: UInt32) -> [UInt16] { Array(String(Unicode.Scalar(codePoint)!).utf16) }
}
