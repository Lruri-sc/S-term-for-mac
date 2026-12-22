import CoreText
import Foundation

/// 随 app 打包的字体：目录里的 fonts.json 列出文件和它们的家族名。
/// 原版把它们当网页字体注册，所以同名时排在系统字体前面，家族名不分大小写。
final class BundledFonts {
    private struct Entry: Decodable {
        let file: String
        let families: [String]
        let fallback: Bool

        private enum Key: CodingKey { case file, families, fallback }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Key.self)
            file = try container.decode(String.self, forKey: .file)
            families = try container.decode([String].self, forKey: .families)
            fallback = (try? container.decode(Bool.self, forKey: .fallback)) ?? false
        }
    }

    /// 一条写坏了不连累别的
    private struct Lenient: Decodable {
        let entry: Entry?
        init(from decoder: Decoder) { entry = try? Entry(from: decoder) }
    }

    private var files: [String: URL] = [:]
    private var typefaces: [URL: Typeface?] = [:]
    /// 接在每个字体列表末尾的家族（图标字体）
    let fallbackFamilies: [String]

    init(directory: URL?) {
        guard let directory, let data = try? Data(contentsOf: directory.appendingPathComponent("fonts.json")),
              let entries = try? JSONDecoder().decode([Lenient].self, from: data).compactMap(\.entry) else {
            fallbackFamilies = []
            return
        }
        for entry in entries where !entry.file.isEmpty {
            for family in entry.families { files[BundledFonts.folded(family)] = directory.appendingPathComponent(entry.file) }
        }
        fallbackFamilies = entries.filter(\.fallback).flatMap(\.families)
    }

    func typeface(_ family: String) -> Typeface? {
        guard let file = files[BundledFonts.folded(family)] else { return nil }
        if let known = typefaces[file] { return known }
        // 从数据建而不从路径建：否则系统会换成装着的同名字体
        let descriptor = (try? Data(contentsOf: file, options: .mappedIfSafe)).flatMap { CTFontManagerCreateFontDescriptorFromData($0 as CFData) }
        let typeface = descriptor.map { descriptor -> Typeface in
            let font = CTFontCreateWithFontDescriptor(descriptor, 0, nil)
            return Typeface(font, program: FontProgram(font), isBundled: true)
        }
        typefaces[file] = typeface
        return typeface
    }

    private static func folded(_ family: String) -> String { family.folding(options: .caseInsensitive, locale: nil) }
}
