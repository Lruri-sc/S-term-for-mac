import CICU
import XCTest
@testable import TextStack

final class SegmentationTests: XCTestCase {
    private func ends(_ text: String) -> [Int] { RunSegmenter.segments(of: Array(text.utf16)).map(\.end) }
    private func priorities(_ text: String) -> [FontPriority] { RunSegmenter.segments(of: Array(text.utf16)).map(\.priority) }

    func testScripts() {
        XCTAssertEqual(ends("abc, 123!"), [9], "全是单字节字符就不切")
        XCTAssertEqual(ends("abc你好"), [3, 5])
        XCTAssertEqual(ends("你好abc привет"), [2, 6, 12], "空格跟着前面走")
        XCTAssertEqual(ends("ひらカナ漢字"), [4, 6], "平假名、片假名算一种，汉字另算")
        XCTAssertEqual(RunSegmenter.segments(of: Array("абв".utf16)).first?.script, 8)
    }

    func testEmoji() {
        XCTAssertEqual(priorities("a\u{1F600}b"), [.text, .emoji, .text])
        XCTAssertEqual(priorities("\u{2764}"), [.text])
        XCTAssertEqual(priorities("\u{2764}\u{FE0F}"), [.emojiWithSelector])
        XCTAssertEqual(priorities("\u{2764}\u{FE0E}"), [.textWithSelector])
        XCTAssertEqual(ends("\u{1F468}\u{200D}\u{1F469}\u{1F1E8}\u{1F1F3}"), [9], "相连的表情在一段里")
    }

    func testLoneSurrogates() {
        XCTAssertEqual(RunSegmenter.segments(of: [0xD83D, 0x4F60, 0xDE00]).last?.end, 3)
    }

    /// canvas 量字宽时怎么切词
    func testCanvasWords() {
        func words(_ text: String) -> [String] {
            let units = Array(text.utf16)
            return WordSegmenter.words(in: units, 0..<units.count, isRightToLeft: false).map { String(decoding: units[$0], as: UTF16.self) }
        }
        XCTAssertEqual(words("ab  c"), ["ab", " ", " ", "c"])
        XCTAssertEqual(words("a中文b"), ["a", "中", "文", "b"])
    }
}
