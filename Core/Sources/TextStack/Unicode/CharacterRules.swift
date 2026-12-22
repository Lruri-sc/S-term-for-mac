/// Blink 对单个字符的分类（platform/text/character.h）
enum CharacterRules {
    static func isSpace(_ c: UInt32) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0xA0 }

    static func isDefaultIgnorable(_ c: UInt32) -> Bool { c < 0x100 ? c == 0xAD : ICU.has(UnicodeProperty.defaultIgnorable, c) }

    /// 不加 letter-spacing 的零宽字符
    static func isZeroWidth(_ c: UInt32) -> Bool {
        c == 0x0C || c == 0x0D || c == 0xFFFC || c == 0x200C || c == 0x200D || isDefaultIgnorable(c)
    }

    /// 字母连写的文种，字母之间不能插 letter-spacing
    static func isCursive(script: Int32) -> Bool { cursiveScripts.contains(script) }

    /// 阿拉伯、蒙古、叙利亚、西非书面文、八思巴、曼达、哈尼菲罗兴亚
    private static let cursiveScripts: Set<Int32> = [2, 27, 34, 87, 90, 84, 182]

    static func isCommonOrInherited(_ c: UInt32) -> Bool { ICU.script(c) <= 1 }

    /// 能不能看出这个字属于哪个文种；没有文种的标点按所在区块猜
    static func hasLikelyScript(_ c: UInt32) -> Bool { !isCommonOrInherited(c) || scriptedBlocks.contains(ICU.block(c)) }

    /// 中日韩标点、平假名、片假名、阿拉伯、泰、希腊、天城、亚美尼亚、格鲁吉亚、卡纳达、哥特
    private static let scriptedBlocks: Set<Int32> = [61, 62, 63, 12, 25, 8, 15, 10, 29, 22, 89]
}
