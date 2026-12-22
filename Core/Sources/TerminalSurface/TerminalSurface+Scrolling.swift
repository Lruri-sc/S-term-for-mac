import CoreGraphics

/// 自己会动的滚动：⌘↑ / ⌘↓ 的动画、拖选拖到边上时的自动滚动
extension TerminalSurface {
    func animateScroll(toTop: Bool) {
        settleRows()
        container.layoutIfNeeded()
        smoothScroll = SmoothScroll(from: Double(container.offset), to: toTop ? 0 : Double(container.maximumOffset), start: clock())
        requestFrame()
    }

    /// 每帧开头走一步
    func stepScrolling(at time: Double) {
        if let animation = smoothScroll {
            container.scroll(to: animation.position(at: time))
            if animation.isFinished(at: time) { smoothScroll = nil }
        }
        if selection.autoscroll != nil, let pointerLocation { selection.stepAutoscroll(pointerX: pointerLocation.x, y: pointerLocation.y) }
    }

    /// 键盘把选区扩到了头，让那一头露出来。最后面是藏起来的那个输入框：翻回去看的时候它贴着容器的下边，
    /// 滚到装得下它的插入点就停，不会一路滚到底
    func revealDocumentEdge(isForward: Bool) {
        guard isForward else { return container.scroll(to: 0) }
        let bottom = (inputAnchor.y + hiddenCaretRect.height) * container.viewport.scale, hidden = bottom - Double(container.viewport.containerPixels.bottom)
        if hidden > 0 { container.scroll(by: hidden.rounded()) }
    }
}
