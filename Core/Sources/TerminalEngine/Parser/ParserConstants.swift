/// 解析器状态（数值要和转移表的低 4 位对上）
enum ParserState {
    static let GROUND: UInt8 = 0
    static let ESCAPE: UInt8 = 1
    static let ESCAPE_INTERMEDIATE: UInt8 = 2
    static let CSI_ENTRY: UInt8 = 3
    static let CSI_PARAM: UInt8 = 4
    static let CSI_INTERMEDIATE: UInt8 = 5
    static let CSI_IGNORE: UInt8 = 6
    static let SOS_PM_APC_STRING: UInt8 = 7
    static let OSC_STRING: UInt8 = 8
    static let DCS_ENTRY: UInt8 = 9
    static let DCS_PARAM: UInt8 = 10
    static let DCS_IGNORE: UInt8 = 11
    static let DCS_INTERMEDIATE: UInt8 = 12
    static let DCS_PASSTHROUGH: UInt8 = 13
}

/// 解析器动作（转移表的高 4 位）
enum ParserAction {
    static let IGNORE: UInt8 = 0
    static let ERROR: UInt8 = 1
    static let PRINT: UInt8 = 2
    static let EXECUTE: UInt8 = 3
    static let OSC_START: UInt8 = 4
    static let OSC_PUT: UInt8 = 5
    static let OSC_END: UInt8 = 6
    static let CSI_DISPATCH: UInt8 = 7
    static let PARAM: UInt8 = 8
    static let COLLECT: UInt8 = 9
    static let ESC_DISPATCH: UInt8 = 10
    static let CLEAR: UInt8 = 11
    static let DCS_HOOK: UInt8 = 12
    static let DCS_PUT: UInt8 = 13
    static let DCS_UNHOOK: UInt8 = 14
}

/// OSC / DCS 内容的长度上限（UTF-16 单元）。超过的整条作废
let PAYLOAD_LIMIT = 10_000_000
