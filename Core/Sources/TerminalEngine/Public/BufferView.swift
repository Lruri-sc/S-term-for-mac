/// 各缓冲区的入口（= term.buffer）
public struct BufferNamespace {
    private let core: CoreTerminal

    init(_ core: CoreTerminal) {
        self.core = core
    }

    /// 正在用的那个
    public var active: BufferView {
        let buffers = core.bufferService.buffers
        return BufferView(buffers.active, isAlternate: buffers.active === buffers.alt)
    }

    /// 普通缓冲区，带历史
    public var normal: BufferView {
        BufferView(core.bufferService.buffers.normal, isAlternate: false)
    }

    /// 备用屏。没激活过时一行都没有
    public var alternate: BufferView {
        BufferView(core.bufferService.buffers.alt, isAlternate: true)
    }
}

/// 一个缓冲区的只读视图（= IBuffer）。指向取得时的那个缓冲区，复位之后要重新取
public struct BufferView {
    public let isAlternate: Bool
    private let buffer: Buffer

    init(_ buffer: Buffer, isAlternate: Bool) {
        self.buffer = buffer
        self.isAlternate = isAlternate
    }

    /// 光标列，0 到 cols；等于 cols 表示这一行刚好写满、还没折行
    public var cursorX: Int { buffer.x }
    /// 光标行，相对 baseY
    public var cursorY: Int { buffer.y }
    /// 视口顶端的行号
    public var viewportY: Int { buffer.ydisp }
    /// 屏幕第一行的行号，也就是历史行数
    public var baseY: Int { buffer.ybase }
    /// 总行数，含历史
    public var length: Int { buffer.lines.length }

    /// 取一行，越界返回 nil
    public func getLine(_ y: Int) -> BufferLine? {
        y >= 0 && y < buffer.lines.length ? buffer.lines.get(y) : nil
    }
}
