import CoreGraphics

/// 按住拖到边上时自动滚动
struct Autoscroll {
    enum Target { case terminal, findField }

    let target: Target
    /// 上一帧滚动过：选区要跟着更新
    var didScroll = false

    private static let belt = 20.0

    /// 指针越过了离边 20 设备像素的那条线时，要让哪个位置滚进视野；没越过是 nil。`position`、`range` 都是设备像素
    static func destination(for position: Double, in range: ClosedRange<Double>) -> Double? {
        if position < range.lowerBound + belt { return position - belt }
        if position > range.upperBound - belt { return position + belt }
        return nil
    }
}

extension SelectionController {
    /// 一次拖动只在刚选中东西的那一刻决定滚哪里：指针当时压着谁就滚谁，压着边距就一直不滚
    func beginAutoscroll(atX x: Double, y: Double) {
        guard press?.mayAutoscroll == true, selection == .findField ? find.field.selection.isRange : !isCollapsed else { return }
        press?.mayAutoscroll = false
        switch find.part(atX: x, y: y) {
        case .input where find.layout.maximumScroll > 0: autoscroll = Autoscroll(target: .findField)
        case nil where container.viewport.container.contains(CGPoint(x: x, y: y)): autoscroll = Autoscroll(target: .terminal)
        default: break
        }
    }

    /// 一帧滚一次
    func stepAutoscroll(pointerX x: Double, y: Double) {
        guard let current = autoscroll, press != nil else { return }
        if current.didScroll { updateSelection(draggedToX: x, y: y) }
        let pointer = container.viewport.snapped(CGPoint(x: x, y: y)), scale = container.viewport.scale
        switch current.target {
        case .terminal:
            let box = container.viewport.containerPixels, before = container.offset
            if let target = Autoscroll.destination(for: pointer.y * scale, in: Double(box.y)...Double(box.bottom)) {
                container.scroll(revealing: Int(target) - box.y + before)
            }
            autoscroll?.didScroll = container.offset != before
        case .findField:
            let box = find.layout.input, before = find.scroll
            if let target = Autoscroll.destination(for: pointer.x * scale, in: box.minX...box.maxX) {
                find.scrollField(revealing: target - box.minX + Double(before))
            }
            autoscroll?.didScroll = find.scroll != before
        }
    }
}
