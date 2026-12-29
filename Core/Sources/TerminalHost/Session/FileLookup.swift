import Darwin
import Dispatch

/// 问磁盘哪个文件真的有。文件在断了的网络盘上时，问一下要卡很久，所以放到后台去问，等一小会儿没回音就当没有
public final class FileLookup {
    private static let patience = DispatchTimeInterval.milliseconds(100)

    private final class Answer { var index: Int? }

    private let queue = DispatchQueue(label: "file-lookup", qos: .userInteractive)
    private let asking = DispatchGroup()

    public init() {}

    /// `paths` 里第一个有的；相对路径从 `directory` 算起。在主线程上用
    public func firstExisting(_ paths: [String], in directory: String?) -> Int? {
        // 上一次还没回音，再问也是等
        guard asking.wait(timeout: .now()) == .success else { return nil }
        let answer = Answer(), deadline = DispatchTime.now() + FileLookup.patience
        queue.async(group: asking) {
            // 等的人已经走了，后面的不用再问
            answer.index = paths.firstIndex { DispatchTime.now() < deadline && FileLookup.exists(FileLookup.absolute($0, in: directory)) }
        }
        return asking.wait(timeout: deadline) == .success ? answer.index : nil
    }

    /// 完整的路径。~ 是家目录；不知道现在在哪个目录，相对路径就说不清
    public static func absolute(_ path: String, in directory: String?) -> String? {
        if path.hasPrefix("/") { return path }
        if path == "~" || path.hasPrefix("~/") { return HostUser.homeDirectory + path.dropFirst() }
        return directory.map { $0 + "/" + path }
    }

    private static func exists(_ path: String?) -> Bool {
        var info = stat()
        return path.map { stat($0, &info) == 0 } ?? false
    }
}
