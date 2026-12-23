import Combine
import Foundation

/// 正在用的配置，几个窗口共用一份。配置文件一改就重新读，开着的窗口都跟着变。只在主线程用
public final class LiveSettings {
    public static let shared = LiveSettings()

    public struct State: Equatable {
        public fileprivate(set) var settings = Settings()
        /// 配置文件里写错的地方，一条一句。用户点掉之后也是空的，文件再改过才重新列出来
        fileprivate(set) var mistakes: [String] = []

        /// 显示给用户看的，一个元素一行。太多就先列几条，改完再看剩下的
        public var notice: [String] {
            guard !mistakes.isEmpty else { return [] }
            return ["Check ~/chloe-term/config.txt"] + (mistakes.count > 6 ? mistakes.prefix(5) + ["and \(mistakes.count - 5) more"] : mistakes)
        }
    }

    @Published public private(set) var state = State()

    private let store: SettingsStore
    private var reading = SettingsStore.Reading()
    /// 文件在，但打不开的背景图
    private var brokenImage: String?
    private var isDismissed = false
    private lazy var watcher = FileWatcher(path: store.configPath) { [weak self] in self?.reload() }
    private let imageQueue = DispatchQueue(label: "com.s.term.background-image", qos: .utility)

    /// `homeDirectory`：测试时可以指到临时目录
    public init(homeDirectory: String = HostUser.homeDirectory) { store = SettingsStore(homeDirectory: homeDirectory) }

    /// 开新窗口之前调用：没有配置文件就建一个；刚改的也马上读进来，不等系统通知
    public func refresh() {
        store.prepareConfigFile()
        reload()
    }

    public func dismissMistakes() {
        isDismissed = true
        update()
    }

    private func reload() {
        watcher.follow()                           // 先盯上再读，读的时候又改了也不会漏
        let new = store.read()
        if new != reading {
            reading = new
            isDismissed = false
            update()
        }
        checkImage()
    }

    private func update() {
        // 整份都没法用就接着用原来的。编辑器存盘时文件可能有一小会儿不在，也一样
        var next = State(settings: reading.settings ?? state.settings, mistakes: reading.mistakes)
        if let image = next.settings.backgroundImage, image == brokenImage {
            next.settings.backgroundImage = nil    // 换成好的图之后再填回去，窗口才知道要重新读
            next.mistakes.append("backgroundImage can't be opened: \(store.displayed(image))")
        }
        if isDismissed { next.mistakes = [] }
        if next != state { state = next }
    }

    /// 能不能打开要读了才知道。图可能在网络盘上，或者还没从 iCloud 下载，不能让主线程等
    private func checkImage() {
        guard let image = reading.settings?.backgroundImage else { return }
        imageQueue.async { [weak self] in
            let isPicture = FileAccess.isPicture(image)
            DispatchQueue.main.async {
                guard let self, image == self.reading.settings?.backgroundImage else { return }
                self.brokenImage = isPicture ? nil : image
                self.update()
            }
        }
    }
}
