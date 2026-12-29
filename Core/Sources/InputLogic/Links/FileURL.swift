import Darwin
import Foundation

/// file:// 网址
public enum FileURL {
    /// 指的是本机上的哪个文件。不是 file://，或者在别的机器上（ssh 过去的程序给的），返回 nil
    public static func path(of url: String) -> String? {
        let scheme = "file://"
        guard url.lowercased().hasPrefix(scheme) else { return nil }
        let rest = url.dropFirst(scheme.count), host = rest.prefix { $0 != "/" }
        guard host.count < rest.count, ["", "localhost", hostName].contains(where: { $0.caseInsensitiveCompare(host) == .orderedSame }) else { return nil }
        let path = String(rest.dropFirst(host.count).prefix { $0 != "?" && $0 != "#" })
        return path.removingPercentEncoding ?? path
    }

    private static var hostName: String {
        var name = [CChar](repeating: 0, count: Int(MAXHOSTNAMELEN) + 1)
        return gethostname(&name, name.count - 1) == 0 ? String(cString: name) : ""
    }
}
