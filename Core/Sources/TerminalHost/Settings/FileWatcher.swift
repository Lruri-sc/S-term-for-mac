import CoreServices
import Foundation

/// 盯着一个文件，它变了就在主线程回调。按路径盯，不按打开的文件盯：编辑器存盘大多是写一个新文件换上去。
final class FileWatcher {
    private let path: String
    private let onChange: () -> Void
    private var stream: FSEventStreamRef?
    /// 正盯着的是哪个文件，软链接的话是它最后指着的那个
    private var target: String?

    /// 攒这么多秒再通知一次。有的编辑器先把文件清空再写，太急的话会读到半截
    private static let latency = 0.2

    init(path: String, onChange: @escaping () -> Void) {
        self.path = path
        self.onChange = onChange
    }

    deinit { stop() }

    /// 开始盯。已经在盯着的话，看看链接是不是改指了别处
    func follow() {
        let found = resolvedPath
        // 文件这会儿不在，就还盯着原来的地方，等它回来
        guard stream == nil || (found != nil && found != target) else { return }
        stop()
        target = found
        // 链接由系统自己解析，盯到的是它指着的文件；链接本身换了，要靠所在的目录才知道
        let watched = [(path as NSString).deletingLastPathComponent, path]
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, watcher, _, _, _, _ in
            guard let watcher else { return }
            // 出了回调再去读：那时才能把监视流换掉
            DispatchQueue.main.async { [weak watcher = Unmanaged<FileWatcher>.fromOpaque(watcher).takeUnretainedValue()] in watcher?.onChange() }
        }
        stream = FSEventStreamCreate(nil, callback, &context, watched as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), Self.latency,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    private func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private var resolvedPath: String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
