/// 7 位字符集（ISO 2022 指定的那些）：把个别 ASCII 位置换成别的字符
struct Charset {
    /// 选择它的标志字符，如 ESC ( 0 里的 0；别名取第一个
    let name: Character
    private let map: [UInt16]

    init(_ name: Character, _ from: String, _ to: String) {
        self.name = name
        var map = [UInt16](repeating: 0, count: 128)
        for (source, target) in zip(from.utf16, to.utf16) {
            map[Int(source)] = target
        }
        self.map = map
    }

    /// code 对应的字符，没有就是它自己。code < 128
    @inline(__always)
    func translate(_ code: UInt32) -> UInt32 {
        let mapped = map[Int(code)]
        return mapped == 0 ? code : UInt32(mapped)
    }
}

/// 默认字符集：US ASCII，不转换
let DEFAULT_CHARSET: Charset? = nil

/// ESC ( 后面的标志 → 字符集。值是 nil 表示不转换，查不到键表示不认识这个标志
let CHARSETS: [Character: Charset?] = {
    // DEC 特殊字符与画线
    let decSpecialGraphics = Charset("0", "`abcdefghijklmnopqrstuvwxyz{|}~", "◆▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·")
    let british = Charset("A", "#", "£")
    // [ 在原版里对应两个字符的 "ij"，但打印时只取第一个
    let dutch = Charset("4", "#@[\\]{|}~", "£¾i½|¨f¼´")
    let finnish = Charset("C", "[\\]^`{|}~", "ÄÖÅÜéäöåü")
    let french = Charset("R", "#@[\\]{|}~", "£à°ç§éùè¨")
    let frenchCanadian = Charset("Q", "@[\\]^`{|}~", "àâçêîôéùèû")
    let german = Charset("K", "@[\\]{|}~", "§ÄÖÜäöüß")
    let italian = Charset("Y", "#@[\\]`{|}~", "£§°çéùàòèì")
    let norwegianDanish = Charset("E", "@[\\]^`{|}~", "ÄÆØÅÜäæøåü")
    let spanish = Charset("Z", "#@[\\]{|}", "£§¡Ñ¿°ñç")
    let swedish = Charset("H", "@[\\]^`{|}~", "ÉÄÖÅÜéäöåü")
    let swiss = Charset("=", "#@[\\]^_`{|}~", "ùàéçêîèôäöüû")
    return [
        "0": decSpecialGraphics, "A": british, "B": nil, "4": dutch, "C": finnish, "5": finnish, "R": french,
        "Q": frenchCanadian, "K": german, "Y": italian, "E": norwegianDanish, "6": norwegianDanish,
        "Z": spanish, "H": swedish, "7": swedish, "=": swiss
    ]
}()
