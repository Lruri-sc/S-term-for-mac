/// 程序要了哪种鼠标跟踪。rawValue 和引擎 modes.mouseTrackingMode 的取值一致。
public enum MouseTrackingMode: String {
    case none
    /// \e[?9h：只报按下
    case x10
    /// \e[?1000h：按下、松开、滚轮
    case vt200
    /// \e[?1002h：再加按住键时的移动
    case drag
    /// \e[?1003h：再加没按键时的移动
    case any
}

/// 鼠标键，rawValue 是协议里的编号
public enum MouseButton: Int {
    case left = 0, middle = 1, right = 2
}

/// 屏幕上的一格，都从 0 数；row 是屏幕行，不含回滚区
public struct GridCell: Equatable {
    public var column: Int
    public var row: Int

    public init(column: Int, row: Int) {
        self.column = column
        self.row = row
    }
}

/// 一个鼠标事件处理完要做的事
public struct MouseOutcome: Equatable {
    /// 依次写给程序。这些不算键盘输入：不把视口拉回底部，也不算"用户敲过键"。
    public var input: [PTYInput]
    /// 对应 e.preventDefault()：为 true 时不能再做默认动作（开始选中文字、滚动回滚区）
    public var preventsDefault: Bool

    static let ignored = MouseOutcome(input: [], preventsDefault: false)
}

/// 程序开了鼠标跟踪时，把鼠标事件按 xterm 协议编码送给它；没开但在 alt screen 里，把滚轮换成方向键。
///
/// cell 参数是"指针在哪一格"，要做命中测试才知道，所以传闭包，用不上的事件不算。
public struct MouseReporter {
    /// 用 SGR 编码（\e[?1006h）还是老式三字节编码。引擎不暴露这个模式，由调用方盯着 1006 的开关来设。
    public var usesSGREncoding = false

    private var pressedButton: MouseButton?
    private var lastReportedCell: GridCell?
    /// 滚轮攒着的零头，单位是行
    private var wheelRemainder = 0.0

    private static let maxLinesPerWheelEvent = 20
    /// 老式编码一个字节放得下的最大行列号（从 1 数）
    private static let legacyCoordinateLimit = 223

    public init() {}

    /// 终端硬重置（RIS）之后回到初始状态
    public mutating func reset() { self = MouseReporter() }

    /// 容器里按下。preventsDefault 为 true 时原版还会把键盘焦点交给终端。
    public mutating func mouseDown(_ button: MouseButton, modifiers: KeyModifiers, mode: MouseTrackingMode, cell: () -> GridCell) -> MouseOutcome {
        // 按住 Shift 点击仍然走选中复制，这是 xterm 的惯例
        guard mode != .none, !modifiers.contains(.shift) else { return .ignored }
        let cell = cell()
        pressedButton = button
        lastReportedCell = cell
        return MouseOutcome(input: report(button.rawValue + modifierBits(modifiers, mode), at: cell, release: false), preventsDefault: true)
    }

    /// 松开。整个窗口（包括拖到窗口外面）的都要送进来：按下既然报了，松开就一定要报，哪怕这时按着 Shift。
    public mutating func mouseUp(modifiers: KeyModifiers, mode: MouseTrackingMode, cell: () -> GridCell) -> MouseOutcome {
        let button = pressedButton
        pressedButton = nil
        guard mode != .none, mode != .x10, let button else { return .ignored }
        return MouseOutcome(input: report(button.rawValue + modifierBits(modifiers, mode), at: cell(), release: true), preventsDefault: true)
    }

    /// 移动。也是整个窗口的都要送进来；isInsideContainer 是指针底下的东西在不在终端容器里。
    public mutating func mouseMoved(isInsideContainer: Bool, modifiers: KeyModifiers, mode: MouseTrackingMode, cell: () -> GridCell) -> MouseOutcome {
        guard mode == .drag || mode == .any else { return .ignored }
        guard pressedButton != nil || (mode == .any && isInsideContainer) else { return .ignored }
        let cell = cell()
        guard cell != lastReportedCell else { return .ignored }
        lastReportedCell = cell
        let button = pressedButton?.rawValue ?? 3
        return MouseOutcome(input: report(32 + button + modifierBits(modifiers, mode), at: cell, release: false), preventsDefault: false)
    }

    /// 滚轮，CSS px，向下为正。preventsDefault 为 false 时由容器自己滚回滚区。
    public mutating func wheel(_ delta: Double, rowHeight: Double, modifiers: KeyModifiers, mode: MouseTrackingMode,
                               isAlternateScreen: Bool, applicationCursorKeys: Bool, cell: () -> GridCell) -> MouseOutcome {
        guard mode != .none || isAlternateScreen else { return .ignored }
        let lines = takeWholeLines(delta, rowHeight: rowHeight)
        guard abs(lines) >= 1 else { return MouseOutcome(input: [], preventsDefault: true) }
        let isDown = lines > 0
        let count = Int(min(abs(lines), Double(Self.maxLinesPerWheelEvent)))
        if mode == .none {
            let arrow = utf16((applicationCursorKeys ? "\u{1B}O" : "\u{1B}[") + (isDown ? "B" : "A"))
            return MouseOutcome(input: [.text(Array(repeatElement(arrow, count: count).joined()))], preventsDefault: true)
        }
        let one = report((isDown ? 65 : 64) + modifierBits(modifiers, mode), at: cell(), release: false)
        return MouseOutcome(input: Array(repeatElement(one, count: count).joined()), preventsDefault: true)
    }

    /// 右键菜单要不要压下去：程序在用鼠标时右键归它，按住 Shift 除外
    public static func suppressesContextMenu(modifiers: KeyModifiers, mode: MouseTrackingMode) -> Bool {
        mode != .none && !modifiers.contains(.shift)
    }

    /// 换算成行数并取出整行，零头留到下一次；方向一反转零头作废
    private mutating func takeWholeLines(_ delta: Double, rowHeight: Double) -> Double {
        if sign(delta) != sign(wheelRemainder) { wheelRemainder = 0 }
        wheelRemainder += delta / (rowHeight.isNaN || rowHeight == 0 ? 20 : rowHeight)
        let whole = wheelRemainder.rounded(.towardZero)
        wheelRemainder -= whole
        return whole
    }

    private func sign(_ value: Double) -> Int { value > 0 ? 1 : value < 0 ? -1 : 0 }

    private func modifierBits(_ modifiers: KeyModifiers, _ mode: MouseTrackingMode) -> Int {
        if mode == .x10 { return 0 }               // X10 协议没有修饰键
        return (modifiers.contains(.shift) ? 4 : 0) + (modifiers.contains(.option) ? 8 : 0) + (modifiers.contains(.control) ? 16 : 0)
    }

    private func report(_ code: Int, at cell: GridCell, release: Bool) -> [PTYInput] {
        let column = cell.column + 1
        let row = cell.row + 1
        if usesSGREncoding { return [.text(utf16("\u{1B}[<\(code);\(column);\(row)\(release ? "m" : "M")"))] }
        guard column <= Self.legacyCoordinateLimit, row <= Self.legacyCoordinateLimit else { return [] }
        // 老式编码分不出松开的是哪个键：用 3 表示松开，只留修饰键位
        let button = release ? 3 + (code & 28) : code
        return [.legacyMouse(utf16("\u{1B}[M") + [button, column, row].map { UInt16(32 + $0) })]
    }
}
