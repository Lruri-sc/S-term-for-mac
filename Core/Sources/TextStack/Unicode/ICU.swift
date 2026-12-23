import CICU
import Foundation

/// 字符属性。都来自系统的 ICU，苹果自用的那段私用区除外
enum ICU {
    static func mirror(_ character: UInt32) -> UInt32 { UInt32(bitPattern: u_charMirror(Int32(bitPattern: character))) }
    static func pairedBracket(_ character: UInt32) -> UInt32 { UInt32(bitPattern: u_getBidiPairedBracket(Int32(bitPattern: character))) }
    static func block(_ character: UInt32) -> Int32 { ublock_getCode(Int32(bitPattern: character)) }
    static func combiningClass(_ character: UInt32) -> UInt8 { u_getCombiningClass(Int32(bitPattern: character)) }

    static func property(_ character: UInt32, _ property: Int32) -> Int32 { u_getIntPropertyValue(Int32(bitPattern: character), property) }

    static func has(_ property: Int32, _ character: UInt32) -> Bool { u_hasBinaryProperty(Int32(bitPattern: character), property) != 0 }

    /// 系统 ICU 给 U+F7F0...F8FF（苹果自用的私用区）安了属性，Chromium 自带的 ICU 没有
    static func isPrivateUse(_ character: UInt32) -> Bool { (0xE000...0xF8FF).contains(character) || character >= 0xF0000 && character & 0xFFFE != 0xFFFE }

    static func category(_ character: UInt32) -> UInt8 {
        isPrivateUse(character) ? GeneralCategory.privateUse : UInt8(bitPattern: u_charType(Int32(bitPattern: character)))
    }

    static func script(_ character: UInt32) -> Int32 {
        guard !isPrivateUse(character) else { return unknownScript }
        var status: Int32 = 0
        let script = uscript_getScript(Int32(bitPattern: character), &status)
        return status > 0 ? 0 : script
    }

    private static let unknownScript: Int32 = 103

    static func scriptExtensions(_ character: UInt32) -> [Int32] {
        guard !isPrivateUse(character) else { return [unknownScript] }
        var status: Int32 = 0
        var scripts = [Int32](repeating: 0, count: 32)
        let count = uscript_getScriptExtensions(Int32(bitPattern: character), &scripts, 32, &status)
        return status > 0 ? [] : Array(scripts.prefix(Int(count)))
    }

    /// ISO 15924 四字母代码，例如 "Latn"
    static func scriptTag(_ script: Int32) -> UInt32 { scriptTags.indices.contains(Int(script)) ? scriptTags[Int(script)] : tag("Zyyy") }

    private static let scriptTags: [UInt32] = (0..<Int32(256)).map { script in
        guard let name = uscript_getShortName(script) else { return tag("Zyyy") }
        return (0..<4).reduce(0) { $0 << 8 | UInt32(UInt8(bitPattern: name[$1])) }
    }

    // MARK: 规范化

    private static let canonicalNormalizer: OpaquePointer? = {
        var status: Int32 = 0
        return unorm2_getNFCInstance(&status)
    }()
    private static let compatibilityNormalizer: OpaquePointer? = {
        var status: Int32 = 0
        return unorm2_getNFKCInstance(&status)
    }()

    /// 规范分解一层：没有分解返回 nil；单字符分解时 second = 0
    static func decompose(_ character: UInt32) -> (first: UInt32, second: UInt32)? {
        // 最常见的西文和汉字都没有分解，不必去问
        guard character >= 0xC0, !(0x3400..<0xA000).contains(character) else { return nil }
        var units = [UInt16](repeating: 0, count: 8)
        var status: Int32 = 0
        let length = unorm2_getRawDecomposition(canonicalNormalizer, Int32(bitPattern: character), &units, 8, &status)
        guard status <= 0, length > 0 else { return nil }
        let scalars = Array(String(decoding: units.prefix(Int(length)), as: UTF16.self).unicodeScalars)
        return (scalars[0].value, scalars.count > 1 ? scalars[1].value : 0)
    }

    static func compose(_ first: UInt32, _ second: UInt32) -> UInt32? {
        let composed = unorm2_composePair(canonicalNormalizer, Int32(bitPattern: first), Int32(bitPattern: second))
        return composed < 0 ? nil : UInt32(composed)
    }

    /// 有没有规范或兼容分解
    static func hasDecomposition(_ character: UInt32) -> Bool {
        var units = [UInt16](repeating: 0, count: 32)
        var status: Int32 = 0
        return unorm2_getRawDecomposition(compatibilityNormalizer, Int32(bitPattern: character), &units, 32, &status) >= 0
    }
}

/// ICU 的 UProperty 取值（uchar.h）
enum UnicodeProperty {
    static let ideographic: Int32 = 17
    static let defaultIgnorable: Int32 = 5
    static let emoji: Int32 = 57
    static let emojiPresentation: Int32 = 58
    static let emojiModifier: Int32 = 59
    static let emojiModifierBase: Int32 = 60
    static let emojiComponent: Int32 = 61
    static let extendedPictographic: Int32 = 64
    static let eastAsianWidth: Int32 = 0x1004
    static let joiningGroup: Int32 = 0x1006
    static let joiningType: Int32 = 0x1007
    static let bidiPairedBracketType: Int32 = 0x1015
    static let indicSyllabicCategory: Int32 = 0x1017
}

/// Unicode 通用类别（UCharCategory）
enum GeneralCategory {
    static let unassigned: UInt8 = 0
    static let uppercaseLetter: UInt8 = 1
    static let modifierLetter: UInt8 = 4
    static let otherLetter: UInt8 = 5
    static let nonspacingMark: UInt8 = 6
    static let enclosingMark: UInt8 = 7
    static let spacingMark: UInt8 = 8
    static let decimalNumber: UInt8 = 9
    static let otherNumber: UInt8 = 11
    static let spaceSeparator: UInt8 = 12
    static let control: UInt8 = 15
    static let format: UInt8 = 16
    static let privateUse: UInt8 = 17
    static let openPunctuation: UInt8 = 20
    static let closePunctuation: UInt8 = 21
    static let mathSymbol: UInt8 = 24
    static let modifierSymbol: UInt8 = 26
    static let otherSymbol: UInt8 = 27

    @inline(__always) static func isMark(_ category: UInt8) -> Bool { category >= nonspacingMark && category <= spacingMark }
    @inline(__always) static func isLetter(_ category: UInt8) -> Bool { category >= uppercaseLetter && category <= otherLetter }
    /// 没有大小写的文种里算作词的一部分：字母、记号、数字、符号，不算标点和空格
    static func isPartOfWord(_ category: UInt8) -> Bool {
        category == unassigned || category == privateUse || (modifierLetter...otherNumber).contains(category) || (mathSymbol...otherSymbol).contains(category)
    }
}
