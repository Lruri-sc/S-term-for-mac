/// 一条 font-family 在某个样式、字号下对应的字体（对应 Blink 的 FontFallbackList）。排在后面的用到才去找。
final class FontGroup {
    let library: FontLibrary
    let style: FontStyle
    let size: FontSize

    private let families: [FontFamily]
    private var fonts: [SizedFont] = []
    private var nextFamily = 0
    private var isComplete = false

    init(library: FontLibrary, families: [FontFamily], style: FontStyle, size: FontSize) {
        self.library = library
        self.families = families
        self.style = style
        self.size = size
    }

    /// 第一款找得到的字体：行高、装饰线、系统回退都以它为准
    private(set) lazy var primary: SizedFont = font(at: 0) ?? library.lastResort(style, size)!
    /// 制表符用的字体：第一款真有空格字形的
    private(set) lazy var tabFont: SizedFont = {
        var index = 0
        while let font = font(at: index) {
            if font.spaceGlyph != 0 { return font }
            index += 1
        }
        return primary
    }()

    func font(at index: Int) -> SizedFont? {
        while index >= fonts.count, !isComplete { resolveNext() }
        return index < fonts.count ? fonts[index] : nil
    }

    private func resolveNext() {
        while nextFamily < families.count {
            nextFamily += 1
            if let font = font(for: families[nextFamily - 1]) { return fonts.append(font) }
        }
        isComplete = true
        if let font = firstInstalled(GenericFamily.standard(for: library.locale.region)) ?? library.lastResort(style, size) { fonts.append(font) }
    }

    private func font(for family: FontFamily) -> SizedFont? {
        switch family {
        case let .named(name):
            if let font = library.bundledFont(name, style, size) { return font }
            // 列表里最后一个通用族是 -webkit-body 时，Blink 会把系统字体名也一并换成标准字体
            if endsWithBodyFamily { return firstInstalled(GenericFamily.standard(for: library.locale.region)) }
            return library.systemFont(name == "BlinkMacSystemFont" ? GenericFamily.systemUI.rawValue : name, style, size)
        case let .generic(generic):
            let candidates = generic.candidates(for: library.locale.region)
            return firstInstalled(candidates.isEmpty ? [generic.rawValue] : candidates)
        }
    }

    private var endsWithBodyFamily: Bool {
        families.last { if case .generic = $0 { return true } else { return false } } == .generic(.webkitBody)
    }

    private func firstInstalled(_ names: [String]) -> SizedFont? { names.lazy.compactMap { self.library.systemFont($0, self.style, self.size) }.first }
}
