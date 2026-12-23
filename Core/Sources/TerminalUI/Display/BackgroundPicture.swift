import AppKit
import TerminalSurface
import WebKit

/// 读配置里的背景图。位图由 ImageIO 解码；SVG 它不认，AppKit 又画不对百分比、模糊、混合模式这些常见写法，交给系统的 WebKit。
enum BackgroundPicture {
    @MainActor static func load(_ path: String, completion: @escaping (CGImage) -> Void) {
        guard URL(fileURLWithPath: path).pathExtension.lowercased() == "svg" else { return BackgroundImageLoader.load(path, completion: completion) }
        let limit = largestVisibleSize
        DispatchQueue.global(qos: .userInitiated).async {
            guard let data = FileManager.default.contents(atPath: path) else { return }
            Task { @MainActor in
                if let image = await rasterized(data, limit: limit) { completion(image) }
            }
        }
    }

    /// 图从窗口左上角铺起，超出所有屏幕的部分看不见。至少算一块 6K 屏，之后再接大屏也够
    @MainActor private static var largestVisibleSize: CGSize {
        let area = NSScreen.screens.reduce(CGRect.null) { $0.union($1.frame) }, scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 1
        return CGSize(width: max(6016, (area.width * scale).rounded(.up)), height: max(3384, (area.height * scale).rounded(.up)))
    }

    /// 按图里写的尺寸画，一个单位正好是一个设备像素，和位图一样。比 `limit` 还大的只画左上角那块：
    /// 尺寸是图里随便写的，地图、海报整张画出来要几个 GB。
    /// 图是当图片载入的，不能跑脚本，也不能联网。画完网页视图就放掉，WebKit 的几个进程跟着退出。
    @MainActor static func rasterized(_ svg: Data, limit: CGSize) async -> CGImage? {
        let scale = NSScreen.main?.backingScaleFactor ?? 1
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: (limit.width / scale).rounded(.up), height: (limit.height / scale).rounded(.up)), configuration: configuration)
        if view.responds(to: Selector(("_setDrawsBackground:"))) { view.setValue(false, forKey: "drawsBackground") }       // 透明的地方要留着
        let place = """
        const image = new Image()
        image.src = 'data:image/svg+xml;base64,' + data
        await image.decode()
        image.style = 'position: absolute; left: 0; top: 0; transform-origin: 0 0'
        document.documentElement.style.overflow = 'hidden'
        document.body.append(image)
        // naturalWidth 舍掉了小数，要的是四舍五入
        const box = image.getBoundingClientRect(), round = (exact, whole) => Math.abs(exact - whole) < 1 ? Math.round(exact) : whole
        const size = [round(box.width, image.naturalWidth), round(box.height, image.naturalHeight)]
        // 除不尽时用变换来缩：边长不是整数的话，WebKit 会取整再画，边上露缝
        const ratio = size.every(side => side % scale == 0) ? scale : 1
        image.style.width = size[0] / ratio + 'px'
        image.style.height = size[1] / ratio + 'px'
        image.style.transform = `scale(${ratio / scale})`
        return size
        """
        guard let size = try? await view.callAsyncJavaScript(place, arguments: ["data": svg.base64EncodedString(), "scale": scale], in: nil, contentWorld: .defaultClient) as? [Double],
              size.count == 2, size[0] >= 1, size[1] >= 1 else { return nil }
        let width = min(size[0], limit.width), height = min(size[1], limit.height)
        let snapshot = WKSnapshotConfiguration()
        snapshot.rect = CGRect(x: 0, y: 0, width: (width / scale).rounded(.up), height: (height / scale).rounded(.up))
        return try? await view.takeSnapshot(configuration: snapshot).cgImage(forProposedRect: nil, context: nil, hints: nil)?
            .cropping(to: CGRect(x: 0, y: 0, width: width, height: height))
    }
}
