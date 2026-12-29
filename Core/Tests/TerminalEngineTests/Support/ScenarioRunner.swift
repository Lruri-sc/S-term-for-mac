@testable import TerminalEngine

/// 同一段输入的几种喂法，结果应该一样
enum Feeding {
    /// 每一步一次写完
    case whole
    /// 一次只给一个 UTF-16 单元
    case unitByUnit
    /// 走码点入口，每一步一次写完
    case codePoints
    /// 走码点入口，一次一个
    case codePointByCodePoint
}

extension Scenario {
    /// 做一遍，返回每次 snapshot 的结果
    func run(_ feeding: Feeding) -> [[String]] {
        let term = Terminal(cols: cols, rows: rows, scrollback: scrollback)
        // app 里 emoji 的宽度和原版不同，这里要和原版比
        term.core.unicodeService.activeVersion = "11"
        let log = EventLog()
        listen(to: term, log, feeding)
        if flags.contains(.events) { listenToAllEvents(of: term, log) }
        let hooks = flags.contains(.hooks) ? installHooks(on: term, log) : []
        var snapshots: [[String]] = []
        for step in steps {
            switch step {
            case .write(let text): write(text, to: term, feeding)
            // 码点入口没法表示拆开的代理对
            case .units(let units): units.withUnsafeBufferPointer(term.write(utf16:))
            case .repeated(let text, let times): write(String(repeating: text, count: times), to: term, feeding)
            case .resize(let cols, let rows): term.resize(cols: cols, rows: rows)
            case .scrollback(let value): term.scrollback = value
            case .scrollLines(let amount): term.scrollLines(amount)
            case .disposeHook(let index): hooks[index].dispose()
            case .clear: term.clear()
            case .reset: term.reset()
            case .snapshot: snapshots.append(snapshot(of: term, log: log))
            }
        }
        return snapshots
    }

    private func write(_ text: String, to term: Terminal, _ feeding: Feeding) {
        switch feeding {
        case .whole:
            term.write(text)
        case .unitByUnit:
            for unit in text.utf16 { [unit].withUnsafeBufferPointer(term.write(utf16:)) }
        case .codePoints:
            text.unicodeScalars.map(\.value).withUnsafeBufferPointer(term.write(utf32:))
        case .codePointByCodePoint:
            for scalar in text.unicodeScalars { [scalar.value].withUnsafeBufferPointer(term.write(utf32:)) }
        }
    }

    private func listen(to term: Terminal, _ log: EventLog, _ feeding: Feeding) {
        term.onData = { log.add("data \(readable($0))") }
        term.onBell = { log.add("bell") }
        term.onTitleChange = { [unowned term] title in
            log.add("title \(readable(title))")
            if flags.contains(.echoesTitle) { write(title, to: term, feeding) }
        }
    }

    private func listenToAllEvents(of term: Terminal, _ log: EventLog) {
        term.onScroll = { log.add("scroll \($0)") }
        term.onLineFeed = { log.add("lineFeed") }
        term.onCursorMove = { log.add("cursorMove") }
        term.onWriteParsed = { log.add("writeParsed") }
        term.onNormalTrim = { log.add("trim \($0)") }
        term.onBufferChange = { log.add("bufferChange \($0.isAlternate ? "alternate" : "normal")") }
        term.onNormalBufferReplaced = { log.add("normalBufferReplaced") }
    }

    private func installHooks(on term: Terminal, _ log: EventLog) -> [HandlerRegistration] {
        func describe(_ params: [[Int]]) -> String {
            params.map { $0.map(String.init).joined(separator: ":") }.joined(separator: ";")
        }
        let parser = term.parser
        return [
            parser.registerCsiHandler(final: "m") { log.add("first m \(describe($0))"); return $0[0][0] == 3 },
            parser.registerCsiHandler(final: "m") { log.add("second m \(describe($0))"); return $0[0][0] == 1 },
            parser.registerCsiHandler(final: "t") { log.add("t \(describe($0))"); return false },
            parser.registerOscHandler(7) { log.add("osc7 [\(readable($0))]"); return true },
            parser.registerDcsHandler(intermediates: "+", final: "q") { log.add("dcs+q \(describe($1)) [\(readable($0))]"); return true },
            parser.registerEscHandler(final: "7") { log.add("esc7"); return false }
        ]
    }
}

/// 控制字符写成 \xNN
private func readable(_ text: String) -> String {
    text.unicodeScalars.map { scalar in
        let isControl = scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
        guard isControl else { return String(scalar) }
        return "\\x" + (scalar.value < 0x10 ? "0" : "") + String(scalar.value, radix: 16)
    }.joined()
}
