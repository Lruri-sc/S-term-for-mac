import XCTest
@testable import TerminalHost

final class UTF8StreamDecoderTests: XCTestCase {
    private func decode(_ bytes: [UInt8], with decoder: inout UTF8StreamDecoder) -> [UInt32] {
        var output: [UInt32] = []
        bytes.withUnsafeBytes { decoder.decode($0, into: &output) }
        return output
    }

    private func bytes(hex: String) -> [UInt8] {
        let digits = Array(hex.utf8).map { UInt8(Character(Unicode.Scalar($0)).hexDigitValue!) }
        return stride(from: 0, to: digits.count, by: 2).map { digits[$0] << 4 | digits[$0 + 1] }
    }

    /// 每一块当场给出什么、最后补出什么，都和 node 的 StringDecoder 一样
    func testMatchesNodeChunkByChunk() {
        compare(Fixtures.node.utf8) { row in
            var decoder = UTF8StreamDecoder()
            var output = row.chunks.map { decode(bytes(hex: $0), with: &decoder) }
            var rest: [UInt32] = []
            decoder.finish(into: &rest)
            output.append(rest)
            return output == row.output ? nil : "\(row.chunks) → \(output)，应为 \(row.output)"
        }
    }

    /// 怎么切块都不影响合起来的结果
    func testChunkBoundariesDoNotMatter() {
        let sample = Array("plain ASCII 够长的一行，走八字节一组的快路径 — é 中文 😀\u{FEFF}\u{10FFFF}\r\n".utf8) + [0xE4, 0xB8, 0x41, 0xF0, 0x9F, 0xFF]
        let whole = Array(String(decoding: sample, as: UTF8.self).unicodeScalars.map(\.value))
        for size in 1...sample.count {
            var decoder = UTF8StreamDecoder()
            var output: [UInt32] = []
            for start in stride(from: 0, to: sample.count, by: size) {
                output += decode(Array(sample[start..<min(start + size, sample.count)]), with: &decoder)
            }
            decoder.finish(into: &output)
            XCTAssertEqual(output, whole, "每块 \(size) 字节")
        }
    }
}
