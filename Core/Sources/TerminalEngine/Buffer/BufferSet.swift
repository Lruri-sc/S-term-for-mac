/// 普通缓冲区 + 备用屏（BufferSet）
final class BufferSet {
    private(set) var normal: Buffer
    private(set) var alt: Buffer
    private(set) var active: Buffer

    /// 切换缓冲区，以及 reset 换掉两个缓冲区之后
    var onBufferActivate: ((Buffer) -> Void)?
    /// reset 换掉普通缓冲区之后，紧跟在 onBufferActivate 后面
    var onNormalBufferReplaced: (() -> Void)?
    /// 普通缓冲区从头上丢行。缓冲区被换掉时自动跟到新的那个上
    var onNormalTrim: ((Int) -> Void)? {
        didSet { normal.onTrim = onNormalTrim }
    }

    private let optionsService: OptionsService
    private let terminalSize: TerminalSize

    init(_ optionsService: OptionsService, _ terminalSize: TerminalSize) {
        self.optionsService = optionsService
        self.terminalSize = terminalSize
        normal = Buffer(true, optionsService, terminalSize)
        normal.fillViewportRows()
        alt = Buffer(false, optionsService, terminalSize)
        active = normal
    }

    func reset() {
        normal = Buffer(true, optionsService, terminalSize)
        normal.fillViewportRows()
        normal.onTrim = onNormalTrim
        alt = Buffer(false, optionsService, terminalSize)
        active = normal
        onBufferActivate?(normal)
        onNormalBufferReplaced?()
    }

    func activateNormalBuffer() {
        if active === normal { return }
        normal.x = alt.x
        normal.y = alt.y
        // 离开时就清空，下次进入时才重新铺行
        alt.markers.removeAll()
        alt.clear()
        active = normal
        onBufferActivate?(normal)
    }

    func activateAltBuffer(_ fillAttr: AttributeData = DEFAULT_ATTR_DATA) {
        if active === alt { return }
        alt.fillViewportRows(fillAttr)
        alt.x = normal.x
        alt.y = normal.y
        active = alt
        onBufferActivate?(alt)
    }

    func resize(_ newCols: Int, _ newRows: Int) {
        normal.resize(newCols, newRows)
        alt.resize(newCols, newRows)
        normal.setupTabStops(newCols)
        alt.setupTabStops(newCols)
    }
}
