/// 解析器状态转移表：下标 = 状态 << 8 | 字符，值 = 动作 << 4 | 下一个状态
final class TransitionTable {
    static let INDEX_STATE_SHIFT: UInt32 = 8
    static let TRANSITION_ACTION_SHIFT: UInt8 = 4
    static let TRANSITION_STATE_MASK: UInt8 = 15
    static let length = 4095

    private let table: UnsafeMutablePointer<UInt8>

    init() {
        table = .allocate(capacity: TransitionTable.length)
        table.initialize(repeating: 0, count: TransitionTable.length)
    }

    deinit {
        table.deallocate()
    }

    @inline(__always)
    subscript(index: Int) -> UInt8 {
        table[index]
    }

    func setDefault(_ action: UInt8, _ next: UInt8) {
        table.update(repeating: action << TransitionTable.TRANSITION_ACTION_SHIFT | next, count: TransitionTable.length)
    }

    func add(_ code: Int, _ state: UInt8, _ action: UInt8, _ next: UInt8) {
        table[Int(state) << TransitionTable.INDEX_STATE_SHIFT | code]
            = action << TransitionTable.TRANSITION_ACTION_SHIFT | next
    }

    func addMany<Codes: Sequence>(_ codes: Codes, _ state: UInt8, _ action: UInt8, _ next: UInt8)
    where Codes.Element == Int {
        for code in codes {
            add(code, state, action, next)
        }
    }
}

/// 可打印的非 ASCII 字符在表里都算这一个
let NON_ASCII_PRINTABLE: UInt32 = 0xA0

/// VT500 转移表，规则来自 https://vt100.net/emu/dec_ansi_parser。
/// 后加的规则会盖掉先加的，所以顺序不能动。
let VT500_TRANSITION_TABLE: TransitionTable = {
    typealias State = ParserState
    typealias Action = ParserAction
    let table = TransitionTable()

    let PRINTABLES = 0x20..<0x7F
    let EXECUTABLES = Array(0x00..<0x18) + [0x19] + Array(0x1C..<0x20)
    let PREFIXES = 0x3C...0x3F
    let INTERMEDIATES = 0x20..<0x30
    let PARAMS = 0x30..<0x3C
    let FINALS = 0x40..<0x7F
    let PLACEHOLDER = Int(NON_ASCII_PRINTABLE)

    table.setDefault(Action.ERROR, State.GROUND)
    table.addMany(PRINTABLES, State.GROUND, Action.PRINT, State.GROUND)

    // 任何状态下都成立的规则
    for state in State.GROUND...State.DCS_PASSTHROUGH {
        table.addMany([0x18, 0x1A, 0x99, 0x9A], state, Action.EXECUTE, State.GROUND)
        table.addMany(0x80..<0x90, state, Action.EXECUTE, State.GROUND)
        table.addMany(0x90..<0x98, state, Action.EXECUTE, State.GROUND)
        table.add(0x9C, state, Action.IGNORE, State.GROUND)
        table.add(0x1B, state, Action.CLEAR, State.ESCAPE)
        table.add(0x9D, state, Action.OSC_START, State.OSC_STRING)
        table.addMany([0x98, 0x9E, 0x9F], state, Action.IGNORE, State.SOS_PM_APC_STRING)
        table.add(0x9B, state, Action.CLEAR, State.CSI_ENTRY)
        table.add(0x90, state, Action.CLEAR, State.DCS_ENTRY)
    }

    // 控制字符和 DEL
    table.addMany(EXECUTABLES, State.GROUND, Action.EXECUTE, State.GROUND)
    table.addMany(EXECUTABLES, State.ESCAPE, Action.EXECUTE, State.ESCAPE)
    table.add(0x7F, State.ESCAPE, Action.IGNORE, State.ESCAPE)
    table.addMany(EXECUTABLES, State.OSC_STRING, Action.IGNORE, State.OSC_STRING)
    table.addMany(EXECUTABLES, State.CSI_ENTRY, Action.EXECUTE, State.CSI_ENTRY)
    table.add(0x7F, State.CSI_ENTRY, Action.IGNORE, State.CSI_ENTRY)
    table.addMany(EXECUTABLES, State.CSI_PARAM, Action.EXECUTE, State.CSI_PARAM)
    table.add(0x7F, State.CSI_PARAM, Action.IGNORE, State.CSI_PARAM)
    table.addMany(EXECUTABLES, State.CSI_IGNORE, Action.EXECUTE, State.CSI_IGNORE)
    table.addMany(EXECUTABLES, State.CSI_INTERMEDIATE, Action.EXECUTE, State.CSI_INTERMEDIATE)
    table.add(0x7F, State.CSI_INTERMEDIATE, Action.IGNORE, State.CSI_INTERMEDIATE)
    table.addMany(EXECUTABLES, State.ESCAPE_INTERMEDIATE, Action.EXECUTE, State.ESCAPE_INTERMEDIATE)
    table.add(0x7F, State.ESCAPE_INTERMEDIATE, Action.IGNORE, State.ESCAPE_INTERMEDIATE)

    // OSC
    table.add(0x5D, State.ESCAPE, Action.OSC_START, State.OSC_STRING)
    table.addMany(PRINTABLES, State.OSC_STRING, Action.OSC_PUT, State.OSC_STRING)
    table.add(0x7F, State.OSC_STRING, Action.OSC_PUT, State.OSC_STRING)
    table.addMany([0x9C, 0x1B, 0x18, 0x1A, 0x07], State.OSC_STRING, Action.OSC_END, State.GROUND)
    table.addMany(0x1C..<0x20, State.OSC_STRING, Action.IGNORE, State.OSC_STRING)

    // SOS / PM / APC：整段忽略
    table.addMany([0x58, 0x5E, 0x5F], State.ESCAPE, Action.IGNORE, State.SOS_PM_APC_STRING)
    table.addMany(PRINTABLES, State.SOS_PM_APC_STRING, Action.IGNORE, State.SOS_PM_APC_STRING)
    table.addMany(EXECUTABLES, State.SOS_PM_APC_STRING, Action.IGNORE, State.SOS_PM_APC_STRING)
    table.add(0x9C, State.SOS_PM_APC_STRING, Action.IGNORE, State.GROUND)
    table.add(0x7F, State.SOS_PM_APC_STRING, Action.IGNORE, State.SOS_PM_APC_STRING)

    // CSI
    table.add(0x5B, State.ESCAPE, Action.CLEAR, State.CSI_ENTRY)
    table.addMany(FINALS, State.CSI_ENTRY, Action.CSI_DISPATCH, State.GROUND)
    table.addMany(PARAMS, State.CSI_ENTRY, Action.PARAM, State.CSI_PARAM)
    table.addMany(PREFIXES, State.CSI_ENTRY, Action.COLLECT, State.CSI_PARAM)
    table.addMany(PARAMS, State.CSI_PARAM, Action.PARAM, State.CSI_PARAM)
    table.addMany(FINALS, State.CSI_PARAM, Action.CSI_DISPATCH, State.GROUND)
    table.addMany(PREFIXES, State.CSI_PARAM, Action.IGNORE, State.CSI_IGNORE)
    table.addMany(0x20..<0x40, State.CSI_IGNORE, Action.IGNORE, State.CSI_IGNORE)
    table.add(0x7F, State.CSI_IGNORE, Action.IGNORE, State.CSI_IGNORE)
    table.addMany(FINALS, State.CSI_IGNORE, Action.IGNORE, State.GROUND)
    table.addMany(INTERMEDIATES, State.CSI_ENTRY, Action.COLLECT, State.CSI_INTERMEDIATE)
    table.addMany(INTERMEDIATES, State.CSI_INTERMEDIATE, Action.COLLECT, State.CSI_INTERMEDIATE)
    table.addMany(0x30..<0x40, State.CSI_INTERMEDIATE, Action.IGNORE, State.CSI_IGNORE)
    table.addMany(FINALS, State.CSI_INTERMEDIATE, Action.CSI_DISPATCH, State.GROUND)
    table.addMany(INTERMEDIATES, State.CSI_PARAM, Action.COLLECT, State.CSI_INTERMEDIATE)

    // ESC
    table.addMany(INTERMEDIATES, State.ESCAPE, Action.COLLECT, State.ESCAPE_INTERMEDIATE)
    table.addMany(INTERMEDIATES, State.ESCAPE_INTERMEDIATE, Action.COLLECT, State.ESCAPE_INTERMEDIATE)
    table.addMany(0x30..<0x7F, State.ESCAPE_INTERMEDIATE, Action.ESC_DISPATCH, State.GROUND)
    table.addMany(0x30..<0x50, State.ESCAPE, Action.ESC_DISPATCH, State.GROUND)
    table.addMany(0x51..<0x58, State.ESCAPE, Action.ESC_DISPATCH, State.GROUND)
    table.addMany([0x59, 0x5A, 0x5C], State.ESCAPE, Action.ESC_DISPATCH, State.GROUND)
    table.addMany(0x60..<0x7F, State.ESCAPE, Action.ESC_DISPATCH, State.GROUND)

    // DCS
    table.add(0x50, State.ESCAPE, Action.CLEAR, State.DCS_ENTRY)
    table.addMany(EXECUTABLES, State.DCS_ENTRY, Action.IGNORE, State.DCS_ENTRY)
    table.add(0x7F, State.DCS_ENTRY, Action.IGNORE, State.DCS_ENTRY)
    table.addMany(INTERMEDIATES, State.DCS_ENTRY, Action.COLLECT, State.DCS_INTERMEDIATE)
    table.addMany(PARAMS, State.DCS_ENTRY, Action.PARAM, State.DCS_PARAM)
    table.addMany(PREFIXES, State.DCS_ENTRY, Action.COLLECT, State.DCS_PARAM)
    table.addMany(EXECUTABLES, State.DCS_IGNORE, Action.IGNORE, State.DCS_IGNORE)
    table.addMany(0x20..<0x80, State.DCS_IGNORE, Action.IGNORE, State.DCS_IGNORE)
    table.addMany(EXECUTABLES, State.DCS_PARAM, Action.IGNORE, State.DCS_PARAM)
    table.add(0x7F, State.DCS_PARAM, Action.IGNORE, State.DCS_PARAM)
    table.addMany(PARAMS, State.DCS_PARAM, Action.PARAM, State.DCS_PARAM)
    table.addMany(PREFIXES, State.DCS_PARAM, Action.IGNORE, State.DCS_IGNORE)
    table.addMany(INTERMEDIATES, State.DCS_PARAM, Action.COLLECT, State.DCS_INTERMEDIATE)
    table.addMany(EXECUTABLES, State.DCS_INTERMEDIATE, Action.IGNORE, State.DCS_INTERMEDIATE)
    table.add(0x7F, State.DCS_INTERMEDIATE, Action.IGNORE, State.DCS_INTERMEDIATE)
    table.addMany(INTERMEDIATES, State.DCS_INTERMEDIATE, Action.COLLECT, State.DCS_INTERMEDIATE)
    table.addMany(0x30..<0x40, State.DCS_INTERMEDIATE, Action.IGNORE, State.DCS_IGNORE)
    table.addMany(FINALS, State.DCS_INTERMEDIATE, Action.DCS_HOOK, State.DCS_PASSTHROUGH)
    table.addMany(FINALS, State.DCS_PARAM, Action.DCS_HOOK, State.DCS_PASSTHROUGH)
    table.addMany(FINALS, State.DCS_ENTRY, Action.DCS_HOOK, State.DCS_PASSTHROUGH)
    table.addMany(EXECUTABLES, State.DCS_PASSTHROUGH, Action.DCS_PUT, State.DCS_PASSTHROUGH)
    table.addMany(PRINTABLES, State.DCS_PASSTHROUGH, Action.DCS_PUT, State.DCS_PASSTHROUGH)
    table.add(0x7F, State.DCS_PASSTHROUGH, Action.IGNORE, State.DCS_PASSTHROUGH)
    table.addMany([0x1B, 0x9C, 0x18, 0x1A], State.DCS_PASSTHROUGH, Action.DCS_UNHOOK, State.GROUND)

    // 非 ASCII 字符
    table.add(PLACEHOLDER, State.GROUND, Action.PRINT, State.GROUND)
    table.add(PLACEHOLDER, State.OSC_STRING, Action.OSC_PUT, State.OSC_STRING)
    table.add(PLACEHOLDER, State.CSI_IGNORE, Action.IGNORE, State.CSI_IGNORE)
    table.add(PLACEHOLDER, State.DCS_IGNORE, Action.IGNORE, State.DCS_IGNORE)
    table.add(PLACEHOLDER, State.DCS_PASSTHROUGH, Action.DCS_PUT, State.DCS_PASSTHROUGH)
    return table
}()
