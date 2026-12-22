import Foundation

/// node 的 `path.posix`：全是字符串运算，不碰文件系统（".." 按字面往上退，不解析软链接）。
/// 背景图写成相对路径时最后指到哪个文件由它决定。
enum PosixPath {
    static func isAbsolute(_ path: String) -> Bool { path.utf8.first == UInt8(ascii: "/") }

    static func join(_ parts: String...) -> String {
        let joined = parts.filter { !$0.isEmpty }.joined(separator: "/")
        return joined.isEmpty ? "." : normalize(joined)
    }

    static func normalize(_ path: String) -> String {
        if path.isEmpty { return "." }
        let absolute = isAbsolute(path)
        let trailingSlash = path.utf8.last == UInt8(ascii: "/")
        let body = resolveDots(path, allowAboveRoot: !absolute)
        if body.isEmpty { return absolute ? "/" : trailingSlash ? "./" : "." }
        return (absolute ? "/" : "") + body + (trailingSlash ? "/" : "")
    }

    /// `pathToFileURL` 对路径做的规整：先 `path.resolve`（相对路径从当前目录算起，末尾的斜杠会被吃掉），再把末尾的斜杠补回来
    static func resolvedForFileURL(_ path: String) -> String {
        let absolutePath = isAbsolute(path) ? path : FileManager.default.currentDirectoryPath + "/" + path
        let resolved = "/" + resolveDots(absolutePath, allowAboveRoot: false)
        let endsWithSlash = path.utf8.last == UInt8(ascii: "/")
        return endsWithSlash && resolved != "/" ? resolved + "/" : resolved
    }

    private static func resolveDots(_ path: String, allowAboveRoot: Bool) -> String {
        var segments: [Substring.UTF8View] = []
        for segment in path.utf8.split(separator: UInt8(ascii: "/")) {
            if segment.elementsEqual(".".utf8) { continue }
            guard segment.elementsEqual("..".utf8) else { segments.append(segment); continue }
            if let last = segments.last, !last.elementsEqual("..".utf8) {
                segments.removeLast()
            } else if allowAboveRoot {
                segments.append(segment)
            }
        }
        return segments.map { String(Substring($0)) }.joined(separator: "/")
    }
}
