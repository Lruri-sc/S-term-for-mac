import TerminalEngine

/// 事件记录。连着重复的合成一条，写 xN
final class EventLog {
    private var events: [(text: String, count: Int)] = []

    func add(_ text: String) {
        if events.last?.text == text {
            events[events.count - 1].count += 1
        } else {
            events.append((text, 1))
        }
    }

    func take() -> [String] {
        defer { events = [] }
        return events.map { "event \($0.text)" + ($0.count > 1 ? " x\($0.count)" : "") }
    }
}

/// 终端当前样子的文字版，写法和 generate.mjs 里的 snapshot 一致
func snapshot(of term: Terminal, log: EventLog) -> [String] {
    let buffer = term.buffer.active
    var out = ["\(buffer.isAlternate ? "alternate" : "normal") cursor=\(buffer.cursorX),\(buffer.cursorY) base=\(buffer.baseY) view=\(buffer.viewportY)"]
    let modes = modeNames(term)
    if !modes.isEmpty { out.append("modes " + modes.joined(separator: " ")) }
    for y in 0..<buffer.length {
        guard let line = buffer.getLine(y) else {
            out.append("\(y) 没有这一行")
            continue
        }
        let symbols = (0..<line.length).map { cellSymbol(line, $0) }
        out.append("\(y)\(line.isWrapped ? "+" : " ")|\(symbols.joined())|")
        // 样式相同的连续几格合成一条，没有样式的不列
        let styles = (0..<line.length).map { cellStyle(term, line.attributes($0)) }
        var start = 0
        for x in 1...styles.count where x == styles.count || styles[x] != styles[start] {
            if !styles[start].isEmpty { out.append("  [\(start)-\(x - 1)] \(styles[start])") }
            start = x
        }
    }
    return out + log.take()
}

/// 看得见、不会和别的混淆的字符原样写，其余写码元
private let plainRanges: [ClosedRange<UInt32>] = [0x20...0x7E, 0x2500...0x25FF, 0x4E00...0x9FFF, 0x1F300...0x1FAFF]

/// 每列一个符号：· 没写过字，› 宽字符的后半格，{码元.码元:宽度} 组合字符和看不见的字符（宽度 1 省略）
private func cellSymbol(_ line: BufferLine, _ x: Int) -> String {
    let width = line.width(x)
    var units: [UInt16] = []
    line.appendUTF16(x, to: &units)
    if units.isEmpty && width == 1 { return "·" }
    if units.isEmpty && width == 0 { return "›" }
    if !line.isCombined(x), width > 0, plainRanges.contains(where: { $0.contains(line.codepoint(x)) }) {
        return line.string(x)
    }
    let codes = units.map { String($0, radix: 16) }.joined(separator: ".")
    return width == 1 ? "{\(codes)}" : "{\(codes):\(width)}"
}

private func cellStyle(_ term: Terminal, _ cell: CellAttributes) -> String {
    var words: [String] = []
    if cell.isBold { words.append("bold") }
    if cell.isDim { words.append("dim") }
    if cell.isItalic { words.append("italic") }
    if cell.isBlink { words.append("blink") }
    if cell.isInverse { words.append("inverse") }
    if cell.isInvisible { words.append("invisible") }
    if cell.isStrikethrough { words.append("strikethrough") }
    if cell.isOverline { words.append("overline") }
    if !cell.isFgDefault { words.append("fg=" + colorName(cell.isFgPalette, cell.isFgRGB, cell.fgColor)) }
    if !cell.isBgDefault { words.append("bg=" + colorName(cell.isBgPalette, cell.isBgRGB, cell.bgColor)) }
    if cell.isUnderline {
        let color = colorName(cell.isUnderlineColorPalette, cell.isUnderlineColorRGB, cell.underlineColor)
        words.append("underline=\(cell.underlineStyle)/\(color)")
    }
    if cell.urlId != 0 { words.append("link=\(cell.urlId):\(term.linkURI(id: cell.urlId) ?? "已销号")") }
    return words.joined(separator: " ")
}

private func colorName(_ isPalette: Bool, _ isRGB: Bool, _ value: Int) -> String {
    if isPalette { return "P\(value)" }
    if !isRGB { return "default(\(value))" }
    let hex = String(value, radix: 16)
    return "#" + String(repeating: "0", count: max(6 - hex.count, 0)) + hex
}

/// 只列和初始状态不同的
private func modeNames(_ term: Terminal) -> [String] {
    let modes = term.modes
    var names: [String] = []
    if modes.applicationCursorKeysMode { names.append("cursorKeys") }
    if modes.applicationKeypadMode { names.append("keypad") }
    if modes.bracketedPasteMode { names.append("paste") }
    if modes.insertMode { names.append("insert") }
    if modes.originMode { names.append("origin") }
    if modes.reverseWraparoundMode { names.append("reverseWrap") }
    if modes.sendFocusMode { names.append("focus") }
    if modes.synchronizedOutputMode { names.append("sync") }
    if !modes.wraparoundMode { names.append("noWrap") }
    if term.isCursorHidden { names.append("cursorHidden") }
    if modes.mouseTrackingMode != "none" { names.append("mouse=\(modes.mouseTrackingMode)") }
    return names
}
