import Basics
import CoreGraphics
import Raster
import RowLayout
import TerminalEngine
import TerminalHost

/// 一帧怎么跑
extension TerminalSurface {
    // MARK: 排队

    /// 原版这里各是一个 requestAnimationFrame。必须去重：每次输出都会调，窗口被遮住时帧又会停下来
    func schedule(_ task: FrameQueue.Task) {
        queue.schedule(task)
        requestFrame()
    }

    func requestRender() { schedule(.render) }

    func scrollToBottom() {
        isPinned = true                            // 滚动事件要到下一帧才来，状态先记上
        smoothScroll = nil
        schedule(.scrollToBottom)
    }

    func requestFrame() {
        guard !isFrameRequested else { return }
        isFrameRequested = true
        host?.surfaceNeedsFrame(self)
    }

    // MARK: 跑一帧

    /// 跑一帧，顺序和浏览器一致：自动滚动 → 尺寸变化 → 滚动事件 → 之前排队的事 → 排版。
    /// 返回需要重画的设备像素矩形（空 = 画面没变）
    public func runFrame(at time: Double) -> [PixelRect] {
        isFrameRequested = false
        frameTime = time
        if synchronizedOutput.takeTimeout(at: time) { requestRender() }
        refreshHover()
        stepScrolling(at: time)
        adoptViewport()
        if container.takeScrollEvent() { didScroll() }

        let isIdle = queue.isEmpty
        // 改完尺寸还要按新网格重画一遍。原版要等下一帧，中间会闪过一帧旧内容；这里接着画完再上屏
        var passes = 0
        while !queue.isEmpty, passes < Self.maximumPasses {
            passes += 1
            for task in queue.takeAll() {
                queue.begin(task)
                switch task {
                case .resize: measureWindow()
                case .render: render(at: time)
                case .scrollToBottom: container.scrollToBottom()
                }
            }
        }
        if isIdle { catchUp() }
        settleVisibleRows()
        container.layoutIfNeeded()
        container.commitFrame()

        updateCaretBlink(at: time)
        let next = makeScene(at: time), changes = next.changes(since: scene)
        scene = next
        reportCaret()
        if container.owesScrollEvent || smoothScroll != nil || selection.autoscroll != nil || rows.staleCount > 0 || !queue.isEmpty { requestFrame() }
        return changes
    }

    private static let maximumPasses = 3

    /// 输入法候选框跟着插入点走
    private func reportCaret() {
        let caret = textInput.caretRect
        guard caret != reportedCaret else { return }
        reportedCaret = caret
        host?.surfaceTextInputChanged(self)
    }

    /// 没有别的事件时，最晚什么时候要再跑一帧：光标闪烁、同步输出超时
    public var nextDeadline: Double? {
        [synchronizedOutput.deadline, visibleBlinkChange].compactMap { $0 }.min()
    }

    private var visibleBlinkChange: Double? {
        guard let scene else { return nil }
        let isCursorInView = scene.rows.contains { $0.cursor != nil }
        let blinks = [isCursorInView ? cursorBlink : nil, scene.findBar == nil ? nil : caretBlink].compactMap { $0 }
        return blinks.map { $0.nextChange(after: frameTime) }.min()
    }

    // MARK: 渲染

    /// 让画面跟上引擎
    private func render(at time: Double) {
        if synchronizedOutput.holds(isRequested: terminal.modes.synchronizedOutputMode, at: time) { return }
        let sticks = isPinned, buffer = terminal.buffer.active
        rows.render(buffer, cols: terminal.cols, isDeferrable: deferral(of: buffer))
        placeCursor(buffer, at: time)
        if sticks { container.scrollToBottom() }
        updatePaddingExtension()                   // 视口定好了再算边距该延成什么颜色
        find.refreshAfterRender()
    }

    private func didScroll() {
        isPinned = container.isNearBottom
        updatePaddingExtension()                   // 翻回滚区时收起延色
    }

    private func updatePaddingExtension() {
        let buffer = terminal.buffer.active
        guard buffer.isAlternate || container.isNearBottom else { return paddingExtension = nil }
        paddingExtension = PaddingExtension(buffer, cols: terminal.cols, rows: terminal.rows, in: container, metrics: typesetter.metrics,
                                            palette: typesetter.builder.palette, page: colors, replacing: paddingExtension)
    }

    // MARK: 光标

    private func placeCursor(_ buffer: BufferView, at time: Double) {
        cursorRow?.box.setCursor(nil, at: nil)
        cursorRow?.box.setPreedit(nil, at: nil)
        (cursorRow, cursorBlink) = (nil, nil)
        defer { container.cursorChanged(in: cursorRow) }

        let y = buffer.baseY + buffer.cursorY
        guard rows.rows.indices.contains(y) else { return }
        let row = rows.rows[y], box = row.box
        // 写满一行、还没折行时逻辑光标在 cols，画在最后一个字上
        let spot = box.cursorSpot(line: buffer.getLine(y), cursorX: min(buffer.cursorX, terminal.cols - 1))
        container.layoutIfNeeded()
        moveInput(to: spot, inRow: y)

        if !preedit.isEmpty {
            box.setPreedit(preedit, at: spot)      // 组字期间不画光标块，带下划线的那段就是输入位置
        } else if !terminal.isCursorHidden {
            box.setCursor(cursorStyle(in: box), at: spot)
            if cursorBlinks { cursorBlink = Blink(start: time) }
        }
        if box.preeditRect != nil || box.cursorRect != nil { cursorRow = row }
    }

    private func cursorStyle(in box: RowBox) -> CursorStyle {
        let scale = container.viewport.scale
        var context = lengthContext
        context.lineHeight = box.pitch * scale     // 光标的 line-height 是从所在的行继承来的
        func css(_ length: CSSLength, of base: Double) -> Double { length.devicePixels(in: context, percentBase: base * scale) / scale }
        var style = CursorStyle(width: css(styles.cursorWidth, of: rows.width), height: css(styles.cursorHeight, of: box.height), translateY: 0,
                                color: styles.cursorColor, shape: cursorShape)
        style.translateY = css(styles.cursorTranslateY, of: style.boxHeight)
        return style
    }

    /// 输入法候选框按输入框的位置弹。滚到看不见的地方时夹在容器边上
    private func moveInput(to spot: CursorSpot, inRow index: Int) {
        let origin = container.origin(ofRow: index), box = container.viewport.container, pitch = rows.rows[index].box.pitch
        func clamped(_ value: Double, _ low: Double, _ high: Double) -> Double { (max(low, min(high, value)) + 0.5).rounded(.down) }
        let anchor = CGPoint(x: clamped(origin.x + spot.x, box.minX, box.maxX - 1), y: clamped(origin.y + spot.lineTop + pitch - 1, box.minY, box.maxY - 1))
        inputAnchor = anchor
    }

    // MARK: 欠着的行

    /// 一帧里来了成百上千行时，看不见的先不排版，等闲下来再补
    private func deferral(of buffer: BufferView) -> (Int) -> Bool {
        guard !buffer.isAlternate, !find.isOpen, selection.isCollapsed, rows.pendingCount(buffer) > max(200, 3 * terminal.rows) else { return { _ in false } }
        if isPinned {
            let firstVisible = buffer.length - terminal.rows - Self.margin
            return { $0 < firstVisible }
        }
        let visible = container.visibleRows
        guard let last = visible.last else { return { _ in false } }
        let lastID = rows.rows[last].id + Self.margin
        return { [rows] in $0 < buffer.baseY && rows.rows[$0].id > lastID }        // 光标在屏幕上的某一行，那几行不能欠
    }

    /// 视口外面多留几行：墨迹可能伸进来
    private static let margin = 3

    private func catchUp() {
        guard rows.staleCount > 0 else { return }
        let start = clock()
        container.catchUp { rows.catchUp(terminal.buffer.normal, cols: terminal.cols) { [clock] in clock() - start > Self.catchUpBudget } }
    }

    /// 每帧最多花多少秒补
    private static let catchUpBudget = 0.004

    /// 全部补齐。要离开底部、要搜索、要复制之前调用
    func settleRows() {
        guard rows.staleCount > 0 else { return }
        container.catchUp { rows.catchUp(terminal.buffer.normal, cols: terminal.cols) }
    }

    private func settleVisibleRows() {
        while rows.staleCount > 0 {
            container.layoutIfNeeded()
            let visible = container.visibleRows, wanted = max(0, visible.lowerBound - Self.margin)..<min(rows.rows.count, visible.upperBound + Self.margin)
            guard wanted.contains(where: { rows.rows[$0].isStale }) else { return }
            rows.catchUp(wanted, terminal.buffer.normal, cols: terminal.cols)
        }
    }
}
