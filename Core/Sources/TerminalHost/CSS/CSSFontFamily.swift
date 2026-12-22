/// `font-family` 的文法。这里只管写得对不对，一个个字体名由排字那一层自己去拆
enum CSSFontFamily {
    /// 不带引号时是关键字、后面不能再接别的词
    private static let generics: Set<String> = ["serif", "sans-serif", "cursive", "fantasy", "monospace", "system-ui", "-webkit-body", "math"]
    /// 不带引号时不能单独当字体名
    private static let reserved: Set<String> = ["inherit", "initial", "unset", "revert", "revert-layer", "revert-rule", "default"]

    static func isValid(_ text: String) -> Bool {
        guard let components = CSSSyntax.components(of: text) else { return false }
        var reader = CSSValueReader(components)
        repeat {
            guard consumeFamily(&reader) else { return false }
        } while reader.consumeComma()
        return reader.isAtEnd
    }

    private static func consumeFamily(_ reader: inout CSSValueReader) -> Bool {
        if case .string? = reader.next {
            reader.advance()
            return true
        }
        guard let first = reader.nextKeyword else { return false }
        reader.advance()
        if generics.contains(first) { return true }
        var isSingleWord = true
        while reader.nextKeyword != nil {
            isSingleWord = false
            reader.advance()
        }
        return !isSingleWord || !reserved.contains(first)
    }
}
