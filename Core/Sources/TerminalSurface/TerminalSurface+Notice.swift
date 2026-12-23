import CoreGraphics

/// 右上角的提示。点一下收起来
extension TerminalSurface {
    var noticeBox: NoticeBox? {
        guard !notice.isEmpty else { return nil }
        let top = find.isOpen ? Int(find.layout.bar.maxY.rounded(.up)) : 0
        let content = NoticeBox.Content(lines: notice, top: top, viewport: container.viewport, generation: styleGeneration)
        if let box = cachedNoticeBox, box.content == content { return box }
        let box = NoticeBox(content, typesetter: typesetter)
        cachedNoticeBox = box
        return box
    }

    func isOverNotice(_ x: Double, _ y: Double) -> Bool {
        guard let frame = noticeBox?.frame else { return false }
        let point = container.viewport.snapped(CGPoint(x: x, y: y)), scale = container.viewport.scale
        return (Double(frame.x)..<Double(frame.right)).contains(point.x * scale) && (Double(frame.y)..<Double(frame.bottom)).contains(point.y * scale)
    }

    func dismissNotice() {
        notice = []
        host?.surfaceNoticeDismissed(self)
    }
}
