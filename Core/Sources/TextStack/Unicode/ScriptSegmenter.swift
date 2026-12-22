/// 按文种切分，给没有文种的标点、数字找归属（对应 Blink 的 ScriptRunIterator）
struct ScriptSegmenter {
    private static let common: Int32 = 0, inherited: Int32 = 1, hiragana: Int32 = 20, latin: Int32 = 25

    private struct Bracket {
        let character: UInt32
        var script: Int32
    }

    private let characters: [UInt32]
    private var position = 0
    private var current: [Int32] = [common]
    private var next: [Int32] = []
    private var brackets: [Bracket] = []
    private var unresolvedBrackets = 0
    private var preferredForCommon = common
    private var isFinished = false

    private static let maximumBrackets = 32

    init(_ characters: [UInt32]) { self.characters = characters }

    /// 下一段的末尾（码位下标）和文种
    mutating func nextRun() -> (end: Int, script: Int32)? {
        guard !isFinished else { return nil }
        while position < characters.count {
            let index = position, character = characters[index]
            // 常见情形：整段同一个文种，不用动集合
            if current.count == 1, current[0] > ScriptSegmenter.inherited, ScriptSegmenter.soleScripts[character] == current[0], !isFollowedByInherited(index) {
                position += 1
                continue
            }
            next = scripts(at: index)
            position += 1
            let bracket = ICU.property(character, UnicodeProperty.bidiPairedBracketType)
            if bracket == 1 { openBracket(character) }
            if bracket == 2 { closeBracket(character) }
            if !merge() {
                let script = resolvedScript
                resolveBrackets(as: script, exceptLast: bracket == 1)
                current = next
                return (index, script)
            }
        }
        isFinished = true
        return characters.isEmpty ? nil : (characters.count, resolvedScript)
    }

    private var resolvedScript: Int32 { current[0] == ScriptSegmenter.common ? preferredForCommon : current[0] }

    // MARK: 每个字符可能属于哪些文种

    /// 第一个是首选
    private static let candidates = PagedTable<[Int32]>(compute: computeCandidates)
    /// 只可能属于一个文种、又不是括号的字符；其余为 -1
    private static let soleScripts = PagedTable<Int32> { character in
        let scripts = candidates[character]
        return scripts.count == 1 && ICU.property(character, UnicodeProperty.bidiPairedBracketType) == 0 ? scripts[0] : -1
    }

    private static func computeCandidates(_ character: UInt32) -> [Int32] {
        var primary = ICU.script(character)
        // OpenType 不分平假名、片假名
        if primary == 22 || primary == 54 { primary = hiragana }
        if primary == hiragana { return [hiragana] }
        var scripts = ICU.scriptExtensions(character)
        guard let first = scripts.first, first != primary else { return scripts.isEmpty ? [primary] : scripts }
        if primary == common {
            if scripts.count == 1 { return [common, scripts[0]] }
            moveSmallest(to: 0, in: &scripts)
            return scripts
        }
        if primary == inherited {
            scripts.append(first)
            scripts[0] = inherited
            moveSmallest(to: 1, in: &scripts)
            return scripts
        }
        if let index = scripts.firstIndex(of: primary) {
            scripts.swapAt(0, index)
        } else {
            scripts.append(primary)
            scripts.swapAt(0, scripts.count - 1)
        }
        return scripts
    }

    /// 几个文种里取编号最小的打头，拉丁文排最后
    private static func moveSmallest(to slot: Int, in scripts: inout [Int32]) {
        for i in (slot + 1)..<max(scripts.count, slot + 1) where scripts[slot] == latin || scripts[i] < scripts[slot] { scripts.swapAt(slot, i) }
    }

    /// 后面跟着指明了文种的组合记号
    private func isFollowedByInherited(_ index: Int) -> Bool {
        guard index + 1 < characters.count else { return false }
        let following = ScriptSegmenter.candidates[characters[index + 1]]
        return following[0] == ScriptSegmenter.inherited && following.count > 1
    }

    /// 组合记号的文种信息要提前用在它的底字上，记号自己则跟着底字走
    private func scripts(at index: Int) -> [Int32] {
        var own = ScriptSegmenter.candidates[characters[index]]
        if index > 0, own[0] == ScriptSegmenter.inherited { own = [ScriptSegmenter.inherited] }
        if own[0] == ScriptSegmenter.common, isFollowedByInherited(index) { return Array(ScriptSegmenter.candidates[characters[index + 1]].dropFirst()) }
        return own
    }

    // MARK: 括号：里外两头要归到同一个文种

    private mutating func openBracket(_ character: UInt32) {
        if brackets.count == ScriptSegmenter.maximumBrackets {
            brackets.removeFirst()
            if unresolvedBrackets == ScriptSegmenter.maximumBrackets { unresolvedBrackets -= 1 }
        }
        // 全角括号一定是东亚文字
        if next.count == 1, next[0] == ScriptSegmenter.common, [2, 3, 5].contains(ICU.property(character, UnicodeProperty.eastAsianWidth)) {
            next = ICU.scriptExtensions(0x300C)
        }
        brackets.append(Bracket(character: character, script: ScriptSegmenter.common))
        unresolvedBrackets += 1
    }

    private mutating func closeBracket(_ character: UInt32) {
        let opening = ICU.pairedBracket(character)
        guard let index = brackets.lastIndex(where: { $0.character == opening }) else { return }
        var script = brackets[index].script
        if ScriptSegmenter.isHan(script), let han = current.first(where: ScriptSegmenter.isHan) { script = han }
        if script != ScriptSegmenter.common { next = [script] }
        let dropped = brackets.count - 1 - index
        brackets.removeLast(dropped)
        unresolvedBrackets = max(0, unresolvedBrackets - dropped)
    }

    private static func isHan(_ script: Int32) -> Bool { script == 17 || script == hiragana || script == 5 }

    private mutating func resolveBrackets(as script: Int32, exceptLast: Bool) {
        guard unresolvedBrackets > 0 else { return }
        let end = brackets.count - (exceptLast ? 1 : 0)
        let start = brackets.count - min(unresolvedBrackets, brackets.count)
        for i in start..<max(start, end) { brackets[i].script = script }
        unresolvedBrackets = exceptLast ? 1 : 0
    }

    // MARK: 求交集

    /// 把下一个字符并进当前段；没有共同文种就返回 false
    private mutating func merge() -> Bool {
        let inherited = ScriptSegmenter.inherited, common = ScriptSegmenter.common
        guard !next.isEmpty, !current.isEmpty else { return false }
        if next[0] <= inherited {
            if next.count == 2, current[0] <= inherited, preferredForCommon == common { preferredForCommon = next[1] }
            return true
        }
        if current[0] <= inherited {
            current = next
            return true
        }
        if current.count == 1 { return next.contains(current[0]) }
        var merged: [Int32] = []
        var others = next[...]
        if next.contains(current[0]) {
            merged.append(current[0])
        } else {
            others = others.dropFirst()
            if current.dropFirst().contains(next[0]) { merged.append(next[0]) }
        }
        merged += current.dropFirst().filter { others.contains($0) }
        guard !merged.isEmpty else { return false }
        current = merged
        return true
    }
}
