/// 文种和呈现方式都相同的一段文字，整形以它为单位
struct TextSegment: Equatable {
    var start: Int
    var end: Int
    /// ICU 的 UScriptCode
    var script: Int32
    var priority: FontPriority
}

/// 对应 Blink 的 RunSegmenter
enum RunSegmenter {
    private static let latin: Int32 = 25

    /// 一整段正文。只有单字节字符时整段当拉丁文，不看里面有什么；行内块的占位符不算
    static func segments(of text: [UInt16]) -> [TextSegment] {
        text.allSatisfy { $0 <= 0xFF || $0 == 0xFFFC } ? [whole(text)] : split(text)
    }

    static func whole(_ text: [UInt16]) -> TextSegment { TextSegment(start: 0, end: text.count, script: latin, priority: .text) }

    static func split(_ text: [UInt16]) -> [TextSegment] {
        var characters: [UInt32] = [], offsets: [Int] = []
        characters.reserveCapacity(text.count)
        offsets.reserveCapacity(text.count + 1)
        var i = 0
        while i < text.count {
            offsets.append(i)
            let character = text.codePoint(at: i)
            characters.append(character)
            i += character > 0xFFFF ? 2 : 1
        }
        offsets.append(text.count)

        var scripts = ScriptSegmenter(characters), emoji = EmojiSegmenter(characters)
        var script = (end: 0, script: latin), priority = (end: 0, priority: FontPriority.text)
        var segments: [TextSegment] = []
        var start = 0
        while start < characters.count {
            while script.end <= start, let run = scripts.nextRun() { script = run }
            while priority.end <= start, let run = emoji.next() { priority = run }
            let end = max(min(script.end, priority.end), start + 1)
            segments.append(TextSegment(start: offsets[start], end: offsets[end], script: script.script, priority: priority.priority))
            start = end
        }
        return segments
    }
}

extension Array where Element == UInt16 {
    /// 落单的代理项按它自己的数值返回
    @inline(__always) func codePoint(at i: Int) -> UInt32 {
        let unit = UInt32(self[i])
        guard unit & 0xFC00 == 0xD800, i + 1 < count, self[i + 1] & 0xFC00 == 0xDC00 else { return unit }
        return (unit - 0xD800) << 10 + UInt32(self[i + 1]) - 0xDC00 + 0x10000
    }
}
