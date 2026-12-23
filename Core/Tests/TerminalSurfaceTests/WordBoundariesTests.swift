import Foundation
import XCTest
@testable import TerminalSurface

final class WordBoundariesTests: XCTestCase {
    func testWordsAroundEveryPosition() {
        let words = WordBoundaries(Array("one, two  中文".utf16))
        XCTAssertEqual((0...12).map { words.wordStart(at: $0, side: .next) }, [0, 0, 0, 3, 4, 5, 5, 5, 8, 8, 10, 10, 12])
        XCTAssertEqual((0...12).map { words.wordEnd(at: $0, side: .next) }, [3, 3, 3, 4, 5, 8, 8, 8, 10, 10, 12, 12, 12])
        XCTAssertEqual((0...12).map { words.wordStart(at: $0, side: .previous) }, [0, 0, 0, 0, 3, 4, 5, 5, 5, 8, 8, 10, 10])
        XCTAssertEqual((0...12).map { words.wordEnd(at: $0, side: .previous) }, [0, 3, 3, 3, 4, 5, 8, 8, 8, 10, 10, 12, 12])
        XCTAssertEqual((0...12).map(words.nextWord(after:)), [3, 3, 3, 4, 8, 8, 8, 8, 12, 12, 12, 12, 12])
        XCTAssertEqual((0...12).map(words.previousWord(before:)), [0, 0, 0, 0, 3, 3, 5, 5, 5, 5, 5, 10, 10])
    }

    /// 一长串标点、表情要一格一格地跳过去，每一格都从头找词界的话要好几秒
    func testJumpingOverALongRun() {
        for unit in ["😀", ". "] {
            let text = Array(String(repeating: unit, count: 50_000).utf16), start = Date(), words = WordBoundaries(text)
            _ = (words.nextWord(after: 0), words.previousWord(before: text.count))
            XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        }
    }
}
