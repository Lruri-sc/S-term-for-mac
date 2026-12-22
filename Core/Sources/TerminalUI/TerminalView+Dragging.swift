import AppKit
import TerminalSurface

/// 文件和文字拖进来、选中的文字拖出去
extension TerminalView {
    static let acceptedDropTypes: [NSPasteboard.PasteboardType] = [.fileURL, .string]

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { surface.dragLeft() }

    private func dropOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil), types = sender.draggingPasteboard.types ?? []
        let hasFiles = types.contains(.fileURL), allowed = sender.draggingSourceOperationMask
        guard hasFiles || types.contains(.string) else { return [] }
        switch surface.dragOver(x: point.x, y: point.y, hasFiles: hasFiles, mayMove: allowed.contains(.move)) {
        case .none: return []
        case .copy: return allowed.intersection(.copy)
        case .move: return .move
        }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let point = convert(sender.draggingLocation, from: nil), isMove = dropOperation(sender) == .move
        let items = sender.draggingPasteboard.pasteboardItems ?? []
        let paths = items.compactMap { $0.string(forType: .fileURL).flatMap(URL.init(string:))?.standardizedFileReference }
        surface.drop(paths: paths, text: sender.draggingPasteboard.string(forType: .string), x: point.x, y: point.y, moving: isMove)
        return true
    }

    /// 从选区里拖出文字。frame 是图片在视图里的位置
    func dragOut(_ text: String, image: CGImage, frame: CGRect) {
        guard let event = currentDrag else { return }
        let item = NSDraggingItem(pasteboardWriter: text as NSString)
        item.setDraggingFrame(frame, contents: NSImage(cgImage: image, size: frame.size))
        beginDraggingSession(with: [item], event: event, source: self)
    }
}

extension TerminalView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .link, .move]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        // 拖放期间系统接管了鼠标，视图收不到松开；不补上的话终端会以为还按着
        surface.dragOutEnded()
    }
}

private extension URL {
    /// 访达拖过来的可能是 file:///.file/id=… 这种引用地址，换成真正的路径
    var standardizedFileReference: String? { (self as NSURL).filePathURL?.path }
}
