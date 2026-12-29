import AppKit
import UniformTypeIdentifiers

/// 打开输出里提到的文件。
///
/// 终端输出是不可信文本，点一下只能是"拿来看看"，绝不能把文件跑起来，所以不能直接照系统的默认 app 打开：
/// .command 默认交给"终端"执行，.mobileconfig 默认是安装。文字交给编辑器，图片和文档交给看它们的 app，
/// 别的（app、安装包、压缩包……）只在 Finder 里指出来。
struct FileOpener {
    enum Action: Equatable {
        /// 在 Finder 里打开这个文件夹
        case browse
        /// 在 Finder 里选中它
        case reveal
        case open(app: URL)
    }

    /// 系统里登记的 app
    struct Applications {
        var opening: (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
        var openingType: (UTType) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
        var allOpeningType: (UTType) -> [URL] = { NSWorkspace.shared.urlsForApplications(toOpen: $0) }
    }

    var applications = Applications()

    /// 文件已经不在了就什么也不做
    func open(_ path: String, line: Int?, column: Int?) {
        // 要读文件的开头，在网络盘上可能很慢
        DispatchQueue.global(qos: .userInitiated).async {
            guard let file = File(path) else { return }
            DispatchQueue.main.async { perform(action(for: file, hasLine: line != nil), on: file.url, line: line, column: column) }
        }
    }

    func action(for file: File, hasLine: Bool) -> Action {
        switch file.kind {
        case .folder: return .browse
        case .package: return .reveal
        case .text:
            // 网页、表格平时是看排好的样子，指名要看第几行时看的是源文件；.webloc 点开会跳去网站
            let isRendered = file.conforms(to: [.html, .svg, .rtf, .delimitedText])
            let usual = isRendered && hasLine || file.conforms(to: [.internetLocation]) ? nil : applications.opening(file.url)
            let isProse = file.conforms(to: [.text]) && !file.conforms(to: [.sourceCode])
            let editors = [usual, applications.openingType(isProse && !hasLine ? .plainText : .sourceCode), applications.openingType(.plainText)]
            return editors.compactMap { $0 }.first(where: isEditor).map { .open(app: $0) } ?? .reveal
        case .other:
            guard file.conforms(to: [.image, .audiovisualContent, .pdf, .compositeContent, .spreadsheet, .presentation, .epub]),
                  let app = applications.opening(file.url), !isTerminal(app) else { return .reveal }
            return .open(app: app)
        }
    }

    /// 只会拿文件来编辑、查看的 app
    private func isEditor(_ app: URL) -> Bool {
        LineJump(app: app, path: "/", line: 1, column: nil) != nil || !isTerminal(app) && applications.allOpeningType(.plainText).contains { $0.path == app.path }
    }

    /// 终端也说自己能开文本，可拿到脚本是去跑它
    private func isTerminal(_ app: URL) -> Bool {
        let types = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
        return types.contains { $0["CFBundleTypeRole"] as? String == "Shell" }
    }

    private func perform(_ action: Action, on file: URL, line: Int?, column: Int?) {
        switch action {
        case .browse: NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: file.path)
        case .reveal: NSWorkspace.shared.activateFileViewerSelecting([file])
        case .open(let app):
            if let line, let jump = LineJump(app: app, path: file.path, line: line, column: column), jump.run(in: app) { return }
            NSWorkspace.shared.open([file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        }
    }
}

extension FileOpener {
    struct File {
        /// package：Finder 里显示成一个文件的文件夹。有的打开就是运行，有的打开时里面的东西会跟着跑
        enum Kind { case folder, package, text, other }

        /// 软链接已经解开：看的和打开的得是同一个文件
        let url: URL
        let kind: Kind
        private let type: UTType?

        /// 会读文件的开头
        init?(_ path: String) {
            guard let real = realpath(path, nil) else { return nil }
            defer { free(real) }
            url = URL(fileURLWithPath: String(cString: real))
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isRegularFileKey, .contentTypeKey]) else { return nil }
            type = values.contentType
            if values.isDirectory == true {
                kind = values.isPackage == true ? .package : .folder
            } else {
                kind = values.isRegularFile == true && Self.isText(url, type) ? .text : .other
            }
        }

        func conforms(to types: [UTType]) -> Bool { types.contains { type?.conforms(to: $0) ?? false } }

        /// 扩展名靠不住：.ts 登记的是视频，脚本常常没有扩展名。看内容里有没有 NUL、是不是 UTF-8；
        /// 登记是文字的，用别的编码也算
        private static func isText(_ url: URL, _ type: UTType?) -> Bool {
            guard type?.conforms(to: .pdf) != true, let file = try? FileHandle(forReadingFrom: url) else { return false }
            defer { try? file.close() }
            guard let start = try? file.read(upToCount: 8192) ?? Data(), !start.contains(0) else { return false }
            // 截断的地方可能在一个字中间
            return type?.conforms(to: .text) == true || (0...3).contains { String(data: start.dropLast($0), encoding: .utf8) != nil }
        }
    }
}
