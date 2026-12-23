import Carbon
import XCTest
@testable import InputLogic

/// NSEvent → 网页的键盘事件 → 发出去的内容。期望值是真的往原版那份 Chromium 里送 NSEvent 得到的。
final class NativeKeyEventTests: XCTestCase {
    /// 十几种键盘布局上，每个物理键配上各种修饰键，输入法不插手时终端最后收到什么。
    /// 最后一列：send 是 keydown 里发的，type 是浏览器拿按键带的字符补的，paste 是 Shift+Insert 粘贴，- 是什么都没有。
    func testKeyboardLayoutsMatchChromium() throws {
        try compare(with: "nativekeys") { row in
            let native = NativeKeyEvent(kind: .keyDown, keyCode: UInt16(row.int(1)), characters: row.text(3)!, modifierFlags: UInt(row.int(2)))
            let event = DOMKeyEvent(native, layout: FixedLayout(row[4]))!
            let result = KeyEncoder.encode(event, applicationCursorKeys: false)
            var sent = result.output
            var way = result.preventsDefault ? "send" : result.pastesClipboard ? "paste" : "-"
            if way == "-", !event.modifiers.isDisjoint(with: [.control, .command]), let typed = KeypressText.inserted(by: native) {
                (sent, way) = (typed, "type")
            }
            let matches = Array(event.key.string.utf16) == row.text(5)! && event.code == row[6]
                && (KeyEncoder.isAdded(event.key, event.modifiers) || sent == row.text(7) && way == row[8])
            return matches ? nil : "\(event) \(readable(sent)) \(way)"
        }
    }

    /// characters 和 modifierFlags 故意给得不合常理，以及松开、修饰键按下松开
    func testUnusualEventsMatchChromium() throws {
        let kinds: [String: NativeKeyEvent.Kind] = ["down": .keyDown, "up": .keyUp, "flags": .flagsChanged]
        try compare(with: "nativeevents") { row in
            let native = NativeKeyEvent(kind: kinds[row[0]]!, keyCode: UInt16(row.int(1)), characters: row.text(3)!, modifierFlags: UInt(row.int(2)), isRepeat: row.flag(4))
            guard let event = DOMKeyEvent(native, layout: FixedLayout(row[5])) else { return row[6] == "none" ? nil : "nil" }
            let matches = event.phase == (row[6] == "down" ? .down : .up) && Array(event.key.string.utf16) == row.text(7)! && event.code == row[8]
                && Int(event.modifiers.rawValue) == row.int(9) && event.isRepeat == row.flag(10)
            return row[6] != "none" && matches ? nil : "\(event)"
        }
    }

    func testModifierFlags() {
        XCTAssertEqual(KeyModifiers(nsEventFlags: 1 << 17 | 1 << 19), [.shift, .option])
        XCTAssertEqual(KeyModifiers(nsEventFlags: 1 << 18 | 1 << 20 | 1 << 16), [.control, .command])
    }

    /// 期望表里 US 布局的字形是 Chromium 现场换算的；US 每台 mac 都有，拿系统的布局数据再换算一遍
    func testUSLayoutTranslationMatchesChromium() throws {
        let filter = [kTISPropertyInputSourceID as String: "com.apple.keylayout.US"] as CFDictionary
        let sources = try XCTUnwrap(TISCreateInputSourceList(filter, true)).takeRetainedValue() as NSArray
        let layout = try XCTUnwrap(sources.firstObject) as! TISInputSource
        let property = try XCTUnwrap(TISGetInputSourceProperty(layout, kTISPropertyUnicodeKeyLayoutData))
        let layoutData = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        try compare(with: "nativekeys") { row in
            guard row[0] == "US" else { return nil }
            let modifiers = GlyphModifiers(nsEventFlags: UInt(row.int(2)))
            let translation = SystemKeyboardLayout.translate(layoutData: layoutData, keyboardType: 0, keyCode: UInt16(row.int(1)), modifiers: modifiers)
            return translation == FixedLayout(row[4]).translation ? nil : "\(translation)"
        }
    }

    /// 用的是当前选中的布局，所以只验每个布局都一样的空格键
    func testCurrentLayoutIsAvailable() {
        XCTAssertEqual(SystemKeyboardLayout().translate(keyCode: 0x31, modifiers: []), .character(0x20))
    }
}

/// 表里已经记着这个键在那个布局上的字形，不依赖跑测试的机器装了哪些布局
private struct FixedLayout: KeyboardLayout {
    let translation: LayoutTranslation

    init(_ field: String) { translation = field == "dead" ? .deadKey : .character(UInt16(field)!) }

    func translate(keyCode: UInt16, modifiers: GlyphModifiers) -> LayoutTranslation { translation }
}
