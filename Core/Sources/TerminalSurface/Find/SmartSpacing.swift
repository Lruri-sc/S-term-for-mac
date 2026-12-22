import Foundation

/// 在框里把一段字挪个地方时，两边的空格跟着调整，和 mac 上别的文本框一样。
/// 规则照 Blink 的 delete_selection_command.cc、replace_selection_command.cc 和 smart_replace_cf.cc。
enum SmartSpacing {
    /// 拿走 `range` 时实际删掉哪些：两头都没带着空格的话，前面的空格一起删；前面没有就删后面的
    static func removal(of range: Range<Int>, from text: [UInt16]) -> Range<Int> {
        let isSpace = { (index: Int) in text.indices.contains(index) && scalar(text[index]).map(spaces.contains) == true }
        if isSpace(range.lowerBound) || isSpace(range.upperBound - 1) { return range }
        if isSpace(range.lowerBound - 1) { return range.lowerBound - 1..<range.upperBound }
        return isSpace(range.upperBound) ? range.lowerBound..<range.upperBound + 1 : range
    }

    /// 一个词要插到 `offset`：挨着的不是空白、标点、中日韩文字的话，隔一个空格
    static func spaced(_ word: [UInt16], at offset: Int, in text: [UInt16]) -> [UInt16] {
        let previous = String(decoding: text[..<offset].suffix(2), as: UTF16.self).unicodeScalars.last
        let next = String(decoding: text[offset...].prefix(2), as: UTF16.self).unicodeScalars.first
        let space: [UInt16] = [0x20]
        return (previous.map(needNoSpaceAfter.contains) == false ? space : []) + word + (next.map(needNoSpaceBefore.contains) == false ? space : [])
    }

    private static func scalar(_ unit: UInt16) -> Unicode.Scalar? { Unicode.Scalar(unit) }

    private static let spaces = CharacterSet.whitespacesAndNewlines
    private static let needNoSpaceAfter = CharacterSet(charactersIn: "([\"'#$/-`{").union(spaces).union(eastAsian)
    private static let needNoSpaceBefore = CharacterSet(charactersIn: ")].,;:?'!\"%*-/}").union(.punctuationCharacters).union(spaces).union(eastAsian)
    private static let eastAsian = [
        0x1100...0x11FF, 0x2E80...0x2FDF, 0x2FF0...0x31BF, 0x3200...0xA4CF, 0xAC00...0xD7AE,
        0xF900...0xFA5F, 0xFE30...0xFE4F, 0xFF00...0xFFEF, 0x20000...0x2A6D6, 0x2F800...0x2FA1D
    ].reduce(into: CharacterSet()) { set, range in
        if let first = Unicode.Scalar(UInt32(range.lowerBound)), let last = Unicode.Scalar(UInt32(range.upperBound)) { set.insert(charactersIn: first...last) }
    }
}
