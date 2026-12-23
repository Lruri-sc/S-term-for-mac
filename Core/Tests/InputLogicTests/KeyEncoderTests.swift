import XCTest
@testable import InputLogic

final class KeyEncoderTests: XCTestCase {
    /// 每行一个 key + code，后面 32 格是 16 种修饰键 × 光标键模式关 / 开。! 表示连键盘焦点都不拿回来。
    /// 原版没有的几个按键见 testMacEditingKeys
    func testEveryModifierCombinationMatchesOriginal() throws {
        try compare(with: "keydown") { row in
            let key = DOMKey(domString: row.text(0)!)
            for modifiers in 0..<16 where !KeyEncoder.isAdded(key, KeyModifiers(rawValue: UInt8(modifiers))) {
                for mode in 0..<2 {
                    let event = DOMKeyEvent(key: key, code: row[1], modifiers: KeyModifiers(rawValue: UInt8(modifiers)))
                    let result = KeyEncoder.encode(event, applicationCursorKeys: mode == 1)
                    let cell = 2 + modifiers * 2 + mode
                    let isIgnored = row[cell] == "!"
                    let expected = isIgnored ? nil : row.text(cell)
                    if result.output != expected || result.reclaimsKeyboard == isIgnored { return "\(event.modifiers) 光标键模式 \(mode)：\(readable(result.output)) \(result.reclaimsKeyboard)" }
                }
            }
            return nil
        }
    }

    /// Ctrl 加任意一个 BMP 字符。表里只列了有对应控制字符的，其余都应该交还系统。
    func testControlCharacters() throws {
        let expected = try Dictionary(uniqueKeysWithValues: ExpectedRow.load("keydown-ctrl").map { ($0.text(0)![0], $0.text(1)!) })
        for unit in UInt16.min...UInt16.max {
            guard let scalar = Unicode.Scalar(unit) else { continue }
            let event = DOMKeyEvent(key: .character(scalar), code: "", modifiers: .control)
            XCTAssertEqual(KeyEncoder.encode(event, applicationCursorKeys: false).output, expected[unit], "U+\(String(unit, radix: 16))")
        }
    }

    // MARK: 原版没有的按键

    func testMacEditingKeys() {
        for mode in [false, true] {
            XCTAssertEqual(send(.arrowLeft, .command, applicationCursorKeys: mode), "\u{01}")
            XCTAssertEqual(send(.arrowRight, .command, applicationCursorKeys: mode), "\u{05}")
            XCTAssertEqual(send(.backspace, .command, applicationCursorKeys: mode), "\u{15}")
            XCTAssertEqual(send(.enter, .shift, applicationCursorKeys: mode), "\n")
        }
        // 多按了别的修饰键就不是它们了
        for extra in [KeyModifiers.shift, .option, .control] {
            for key in [NamedKey.arrowLeft, .arrowRight, .backspace] { XCTAssertNil(send(key, [.command, extra])) }
        }
        for key in [NamedKey.arrowUp, .arrowDown, .delete, .enter, .home] { XCTAssertNil(send(key, .command)) }
        XCTAssertEqual(send(.enter, [.shift, .control]), "\r")
        XCTAssertEqual(send(.enter, [.shift, .option]), "\u{1B}\r")
    }

    // MARK: 原版测试里点名的按键

    func testApplicationCursorKeys() {
        XCTAssertEqual(send(.arrowUp, applicationCursorKeys: true), "\u{1B}OA")
        XCTAssertEqual(send(.arrowLeft, applicationCursorKeys: true), "\u{1B}OD")
        XCTAssertEqual(send(.arrowUp), "\u{1B}[A")
        XCTAssertEqual(send(.arrowRight), "\u{1B}[C")
    }

    func testEditingKeys() {
        XCTAssertEqual(send(.tab), "\t")
        XCTAssertEqual(send(.tab, .shift), "\u{1B}[Z")
        XCTAssertEqual(send(.delete), "\u{1B}[3~")
        XCTAssertEqual(send(.home), "\u{1B}[H")
        XCTAssertEqual(send(.end), "\u{1B}[F")
        XCTAssertEqual(send(.f5), "\u{1B}[15~")
        XCTAssertEqual(send(.enter), "\r")
        XCTAssertEqual(send(.backspace), "\u{7F}")
        XCTAssertEqual(send(.escape), "\u{1B}")
    }

    func testControlLetters() {
        XCTAssertEqual(send("c", "KeyC", .control), "\u{03}")
        XCTAssertEqual(send("d", "KeyD", .control), "\u{04}")
        XCTAssertEqual(send("l", "KeyL", .control), "\u{0C}")
        XCTAssertEqual(send("z", "KeyZ", .control), "\u{1A}")
        XCTAssertEqual(send("C", "KeyC", [.control, .shift]), "\u{03}")
    }

    func testModifierEncoding() {
        XCTAssertEqual(send(.arrowRight, .control), "\u{1B}[1;5C")
        XCTAssertEqual(send(.arrowUp, .shift), "\u{1B}[1;2A")
        XCTAssertEqual(send(.home, .control), "\u{1B}[1;5H")
        XCTAssertEqual(send(.f5, .shift), "\u{1B}[15;2~")
        XCTAssertEqual(send(.delete, .control), "\u{1B}[3;5~")
        XCTAssertEqual(send(.arrowDown, [.control, .shift]), "\u{1B}[1;6B")
        // 带修饰键时不管光标键模式
        XCTAssertEqual(send(.arrowRight, .control, applicationCursorKeys: true), "\u{1B}[1;5C")
    }

    func testOptionIsMeta() {
        XCTAssertEqual(send(.enter, .option), "\u{1B}\r")
        XCTAssertEqual(send(.backspace, .option), "\u{1B}\u{7F}")
        XCTAssertEqual(send(.arrowLeft, .option), "\u{1B}b")
        XCTAssertEqual(send(.arrowRight, .option), "\u{1B}f")
        XCTAssertEqual(send("ß", "KeyS", .option), "\u{1B}s")
        XCTAssertEqual(send("≥", "Period", .option), "\u{1B}.")
        XCTAssertEqual(send("Í", "KeyS", [.option, .shift]), "\u{1B}S")
        XCTAssertEqual(send("¡", "Digit1", .option), "\u{1B}1")
        XCTAssertEqual(KeyEncoder.encode(DOMKeyEvent(key: .dead, code: "KeyE", modifiers: .option), applicationCursorKeys: false).output, utf16("\u{1B}e"))
    }

    /// PC 键盘的 Insert 键（Apple 键盘上是 Help），mac 报上来的 key 都是 Help
    func testShiftInsertPastes() {
        func press(_ key: NamedKey, _ modifiers: KeyModifiers) -> KeyDownResult {
            KeyEncoder.encode(DOMKeyEvent(key: .named(key), code: "Insert", modifiers: modifiers), applicationCursorKeys: false)
        }
        XCTAssertEqual(press(.help, .shift), KeyDownResult(output: nil, reclaimsKeyboard: true, pastesClipboard: true))
        XCTAssertFalse(press(.help, []).pastesClipboard)
        XCTAssertFalse(press(.help, [.shift, .control]).pastesClipboard)
        XCTAssertFalse(press(.help, [.shift, .command]).pastesClipboard)
        // 别的程序合成出来的、key 真是 Insert 的按键：当编辑键发出去，不粘贴
        XCTAssertEqual(press(.insert, .shift), KeyDownResult(output: utf16("\u{1B}[2;2~"), reclaimsKeyboard: true))
    }

    // MARK: 交给系统的按键

    func testTypingIsLeftToTheInputMethod() {
        for (key, code) in [("a", "KeyA"), ("A", "KeyA"), (" ", "Space"), ("ф", "KeyA"), ("あ", "Digit3")] {
            let result = KeyEncoder.encode(DOMKeyEvent(key: .character(Unicode.Scalar(key)!), code: code), applicationCursorKeys: false)
            XCTAssertEqual(result, KeyDownResult(output: nil, reclaimsKeyboard: true), key)
            XCTAssertFalse(result.preventsDefault)
        }
    }

    func testKeypressMatchesChromium() throws {
        try compare(with: "keypresstext") { row in
            let event = NativeKeyEvent(kind: .keyDown, keyCode: UInt16(row.int(0)), characters: row.text(3)!, modifierFlags: UInt(row.int(1)))
            let text = KeypressText.inserted(by: event, typed: row.text(2))
            return text == row.text(4) ? nil : readable(text)
        }
    }

    /// 按着 Ctrl 时系统不回调 insertText，得拿按键自己带的字符补
    func testCharacterOfUnhandledControlKeys() {
        func inserted(_ characters: String, _ keyCode: UInt16, _ flags: UInt) -> [UInt16]? {
            KeypressText.inserted(by: NativeKeyEvent(kind: .keyDown, keyCode: keyCode, characters: utf16(characters), modifierFlags: flags))
        }
        XCTAssertEqual(inserted("1", 0x12, NSEventFlag.control | NSEventFlag.option), utf16("1"))
        XCTAssertEqual(inserted("ф", 0x00, NSEventFlag.control), utf16("ф"))
        XCTAssertNil(inserted(",", 0x2B, NSEventFlag.control))
        XCTAssertNil(inserted("\u{F703}", 0x7C, NSEventFlag.control), "带的是功能键字符")
        XCTAssertNil(inserted("v", 0x09, NSEventFlag.command))
        XCTAssertNil(inserted("å", 0x00, NSEventFlag.command | NSEventFlag.option))
        // 物理键 B、I 是例外
        XCTAssertEqual(inserted("ç", 0x0B, NSEventFlag.command), utf16("ç"))
        XCTAssertNil(inserted("b", 0x0B, NSEventFlag.command))
    }

    /// 只按 Shift、按 Cmd+C 都不能动选区，否则没法扩选、没法复制
    func testModifiersAloneAndCommandShortcutsKeepTheSelection() {
        for key in [NamedKey.shift, .control, .alt, .meta, .capsLock, .fn] {
            XCTAssertEqual(KeyEncoder.encode(DOMKeyEvent(key: .named(key), code: ""), applicationCursorKeys: false), .ignored)
        }
        XCTAssertEqual(KeyEncoder.encode(DOMKeyEvent(key: .character("c"), code: "KeyC", modifiers: .command), applicationCursorKeys: false), .ignored)
        XCTAssertEqual(KeyEncoder.encode(DOMKeyEvent(key: .named(.arrowUp), code: "ArrowUp", modifiers: .command), applicationCursorKeys: false), .ignored)
    }

    private func send(_ key: NamedKey, _ modifiers: KeyModifiers = [], applicationCursorKeys: Bool = false) -> String? {
        output(DOMKeyEvent(key: .named(key), code: key.rawValue, modifiers: modifiers), applicationCursorKeys)
    }

    private func send(_ character: Unicode.Scalar, _ code: String, _ modifiers: KeyModifiers) -> String? {
        output(DOMKeyEvent(key: .character(character), code: code, modifiers: modifiers), false)
    }

    private func output(_ event: DOMKeyEvent, _ applicationCursorKeys: Bool) -> String? {
        let result = KeyEncoder.encode(event, applicationCursorKeys: applicationCursorKeys)
        XCTAssertEqual(result.preventsDefault, result.output != nil)
        return result.output.map { String(decoding: $0, as: UTF16.self) }
    }
}

extension DOMKey {
    init(domString text: [UInt16]) {
        let string = String(decoding: text, as: UTF16.self)
        if let named = NamedKey(rawValue: string) {
            self = .named(named)
        } else if string == "Dead" {
            self = .dead
        } else if string == "Unidentified" {
            self = .unidentified
        } else {
            self = .character(string.unicodeScalars.first!)
        }
    }
}

extension KeyEncoder {
    /// 原版没有、这里加上的按键：和原版对照时不看它们发了什么
    static func isAdded(_ key: DOMKey, _ modifiers: KeyModifiers) -> Bool {
        switch key {
        case .named(.enter): return modifiers == .shift
        case .named(.arrowLeft), .named(.arrowRight), .named(.backspace): return modifiers == .command
        default: return false
        }
    }
}
