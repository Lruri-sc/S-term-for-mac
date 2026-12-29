/// 终端引擎。等价于 `new Terminal({ cols, rows, scrollback, allowProposedApi: true })`
/// 装上 Unicode11Addon 并把 `unicode.activeVersion` 设成 '11'，只有 emoji 的宽度另算，见 UnicodeEmoji。
///
/// 只在主线程用；事件都是同步回调，触发时机与 @xterm/headless 6.0.0 一致。
public final class Terminal {
    /// 引擎内部，供 Cmd+K 清屏的首行特例这类要直接动缓冲区的地方用
    public let core: CoreTerminal
    /// 登记自定义序列处理函数
    public let parser: ParserHooks

    public init(cols: Int = 80, rows: Int = 30, scrollback: Int = 1200) {
        core = CoreTerminal(cols: cols, rows: rows, scrollback: scrollback)
        core.unicodeService.activeVersion = "emoji"
        parser = ParserHooks(core.inputHandler)
    }

    // MARK: 尺寸与选项

    /// 列数，至少 2
    public var cols: Int { core.bufferService.cols }
    /// 行数，至少 1
    public var rows: Int { core.bufferService.rows }

    /// 历史行数上限。改了立即调整缓冲区，变小时从头上裁
    public var scrollback: Int {
        get { core.optionsService.scrollback }
        set { core.optionsService.scrollback = newValue }
    }

    /// 程序正跑着的时候换历史行数上限。直接改 `scrollback` 的话，原版还会重设滚动区、挪动写满一行的光标：
    /// tmux 这类程序记着自己设过的滚动区，画面就乱了
    public func changeScrollback(to limit: Int) {
        core.optionsService.rawOptions.scrollback = max(0, min(limit, MAX_BUFFER_SIZE))
        core.bufferService.buffers.normal.historyLimitChanged()
    }

    // MARK: 操作

    /// 解析一段文本，返回时已全部处理完
    public func write(_ s: String) {
        Array(s.utf16).withUnsafeBufferPointer(write(utf16:))
    }

    /// 解析一段 JS 字符串。代理对可以跨两次调用
    public func write(utf16: UnsafeBufferPointer<UInt16>) {
        core.writeBuffer.write(utf16)
    }

    /// 解析一段已经解码的码点，效果与拼成 JS 字符串写入相同，省掉一次转码
    public func write(utf32: UnsafeBufferPointer<UInt32>) {
        core.writeBuffer.write(utf32)
    }

    /// 改尺寸，普通缓冲区随列宽回流
    public func resize(cols: Int, rows: Int) {
        core.resize(cols, rows)
    }

    /// 视口往下（负数往上）移动几行，只影响 viewportY
    public func scrollLines(_ amount: Int) {
        core.bufferService.scrollLines(amount)
    }

    /// 清空屏幕和历史，保留光标所在行
    public func clear() {
        core.clear()
    }

    /// 复位，相当于收到 RIS 但不打断正在解析的序列
    public func reset() {
        core.reset()
    }

    // MARK: 状态

    /// 各缓冲区的只读视图
    public var buffer: BufferNamespace { BufferNamespace(core) }

    /// 各项模式的当前值
    public var modes: Modes { Modes(core) }

    /// 程序有没有把光标藏起来（DECTCEM）
    public var isCursorHidden: Bool { core.coreService.isCursorHidden }

    /// `CellAttributes.urlId` 对应的链接地址
    public func linkURI(id: Int) -> String? {
        core.oscLinkService.getLinkData(id).map { String(decoding: $0.uri, as: UTF16.self) }
    }

    // MARK: 事件

    /// 要送回程序的数据：DA、CPR、DSR、DECRQM 等查询的应答
    public var onData: ((String) -> Void)? {
        get { core.coreService.onData }
        set { core.coreService.onData = newValue }
    }

    /// 程序设了窗口标题（OSC 0 / 2）
    public var onTitleChange: ((String) -> Void)? {
        get { core.inputHandler.onTitleChange }
        set { core.inputHandler.onTitleChange = newValue }
    }

    public var onBell: (() -> Void)? {
        get { core.inputHandler.onRequestBell }
        set { core.inputHandler.onRequestBell = newValue }
    }

    /// 一次写入处理完后光标位置变了
    public var onCursorMove: (() -> Void)? {
        get { core.inputHandler.onCursorMove }
        set { core.inputHandler.onCursorMove = newValue }
    }

    /// 滚了一行、清屏、切换缓冲区之后，参数是新的 viewportY
    public var onScroll: ((Int) -> Void)? {
        get { core.bufferService.onScroll }
        set { core.bufferService.onScroll = newValue }
    }

    public var onLineFeed: (() -> Void)? {
        get { core.inputHandler.onLineFeed }
        set { core.inputHandler.onLineFeed = newValue }
    }

    /// 每次写入处理完
    public var onWriteParsed: (() -> Void)? {
        get { core.writeBuffer.onWriteParsed }
        set { core.writeBuffer.onWriteParsed = newValue }
    }

    /// 切换普通 / 备用缓冲区，以及复位之后，参数是现在用的那个
    public var onBufferChange: ((BufferView) -> Void)? {
        didSet {
            core.onBufferActivate = onBufferChange.map { handler in
                { [unowned core] _ in handler(BufferNamespace(core).active) }
            }
        }
    }

    /// 普通缓冲区从头上丢了几行。复位换掉缓冲区之后自动跟到新的那个上
    public var onNormalTrim: ((Int) -> Void)? {
        get { core.bufferService.buffers.onNormalTrim }
        set { core.bufferService.buffers.onNormalTrim = newValue }
    }

    /// 复位把整个普通缓冲区换掉了，紧跟在 onBufferChange 之后
    public var onNormalBufferReplaced: (() -> Void)? {
        get { core.bufferService.buffers.onNormalBufferReplaced }
        set { core.bufferService.buffers.onNormalBufferReplaced = newValue }
    }
}
