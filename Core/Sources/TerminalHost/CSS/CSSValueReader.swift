/// 从头到尾读一串记号。约定：`consume…` 认得就读掉并返回 true，不认得就原地不动。
/// 它是值类型，要"试一下不行再退回来"时存一份副本就行。
struct CSSValueReader {
    private var rest: ArraySlice<CSSComponentValue>
    /// 当前记号前面有没有空白（calc() 里加减号的两边必须有）
    private(set) var followsWhitespace = false

    init(_ components: [CSSComponentValue]) {
        rest = components[...]
        skipWhitespace()
    }

    var next: CSSComponentValue? { rest.first }
    var isAtEnd: Bool { rest.isEmpty }

    /// 下一个记号是关键字时，它的小写形式
    var nextKeyword: String? {
        guard case .ident(let name)? = next else { return nil }
        return CSSSyntax.lowercased(name)
    }

    /// 读掉一个记号和它后面的空白
    mutating func advance() {
        rest = rest.dropFirst()
        skipWhitespace()
    }

    mutating func consume(keyword: String) -> Bool {
        guard nextKeyword == keyword else { return false }
        advance()
        return true
    }

    mutating func consumeComma() -> Bool {
        guard case .comma? = next else { return false }
        advance()
        return true
    }

    mutating func consumeSlash() -> Bool {
        guard case .delimiter("/")? = next else { return false }
        advance()
        return true
    }

    private mutating func skipWhitespace() {
        followsWhitespace = false
        while case .whitespace? = rest.first {
            rest = rest.dropFirst()
            followsWhitespace = true
        }
    }
}
