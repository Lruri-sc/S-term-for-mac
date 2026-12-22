/// 系统按键绑定发来的编辑命令（moveLeft:、deleteWordBackward: ……）
extension TextFieldModel {
    /// 命令名不带冒号。返回 false：查找框不认识它，或者它在这里什么都不做
    mutating func perform(_ command: String) -> Bool {
        let extendSuffix = "AndModifySelection"
        if let movement = Movement(command: command) {
            move(movement)
        } else if command.hasSuffix(extendSuffix), let movement = Movement(command: String(command.dropLast(extendSuffix.count))) {
            extend(movement)
        } else if let deletion = Self.deletions[command] {
            delete(deletion)
        } else {
            switch command {
            case "transpose": transpose()
            case "yank", "yankAndSelect": yank()
            case "selectAll": selectAll()
            case "selectWord": selectWord()
            case "selectLine", "selectParagraph", "selectSentence": selectAll()
            case "delete": if selection.isRange { kill(selection, .backwardDeletion) }
            default: return false
            }
        }
        return true
    }

    // MARK: 移动

    private struct Movement {
        /// 只有一行，所以上下键、整段地走都是到头；和 `boundary`（行首、行尾）的区别只在扩选的时候
        enum Unit { case character, word, line, boundary }
        let unit: Unit
        let isForward: Bool

        init(unit: Unit, isForward: Bool) { (self.unit, self.isForward) = (unit, isForward) }

        init?(command: String) {
            switch command {
            case "moveLeft", "moveBackward": (unit, isForward) = (.character, false)
            case "moveRight", "moveForward": (unit, isForward) = (.character, true)
            case "moveWordLeft", "moveWordBackward": (unit, isForward) = (.word, false)
            case "moveWordRight", "moveWordForward": (unit, isForward) = (.word, true)
            case "moveUp", "moveParagraphBackward": (unit, isForward) = (.line, false)
            case "moveDown", "moveParagraphForward": (unit, isForward) = (.line, true)
            case "moveToBeginningOfLine", "moveToLeftEndOfLine", "moveToBeginningOfParagraph",
                 "moveToBeginningOfDocument", "scrollToBeginningOfDocument": (unit, isForward) = (.boundary, false)
            case "moveToEndOfLine", "moveToRightEndOfLine", "moveToEndOfParagraph",
                 "moveToEndOfDocument", "scrollToEndOfDocument": (unit, isForward) = (.boundary, true)
            default: return nil
            }
        }
    }

    private func target(of movement: Movement, from offset: Int) -> Int {
        switch (movement.unit, movement.isForward) {
        case (.character, false): return GraphemeBoundaries(text).previous(before: offset)
        case (.character, true): return GraphemeBoundaries(text).next(after: offset)
        case (.word, false): return WordBoundaries(text).previousWord(before: offset)
        case (.word, true): return WordBoundaries(text).nextWord(after: offset)
        case (.line, false), (.boundary, false): return 0
        case (.line, true), (.boundary, true): return text.count
        }
    }

    private mutating func move(_ movement: Movement) {
        let caret: Int
        if selection.isRange, movement.unit == .character {
            caret = movement.isForward ? selection.end : selection.start      // 有选区时先收成一个插入点
        } else {
            caret = target(of: movement, from: movement.unit == .word ? selection.extent : movement.isForward ? selection.end : selection.start)
        }
        select(Selection(caret: caret))
    }

    private mutating func extend(_ movement: Movement) {
        var (base, extent) = (selection.base, selection.extent)
        if !selection.isDirectional { (base, extent) = movement.isForward ? (selection.start, selection.end) : (selection.end, selection.start) }

        let target = target(of: movement, from: extent)
        if movement.unit == .boundary, base != extent {
            // 往行首、行尾扩只会越扩越大：挪的是靠那一边的一端，不管它是不是起点
            if movement.isForward == (base < extent) { extent = target } else { base = target }
        } else if movement.unit == .character {
            guard target != extent else { return }               // 到头了
            extent = target
        } else {
            // 往回收的时候停在起点，再按一次才扩到另一边
            let crossesBase = extent < base && target > base || extent > base && target < base
            extent = crossesBase ? base : target
        }
        select(Selection(base: base, extent: extent, isDirectional: true))
    }

    private mutating func selectWord() {
        let words = FieldText(text: text)
        select(Selection(base: words.start(of: .word, at: TextPoint(position: selection.start)), extent: words.end(of: .word, at: TextPoint(position: selection.end))))
    }

    // MARK: 删除

    private struct Deletion {
        let unit: Movement.Unit
        let isForward: Bool
    }

    private static let deletions: [String: Deletion] = [
        "deleteBackward": Deletion(unit: .character, isForward: false),
        "deleteBackwardByDecomposingPreviousCharacter": Deletion(unit: .character, isForward: false),
        "deleteForward": Deletion(unit: .character, isForward: true),
        "deleteWordBackward": Deletion(unit: .word, isForward: false),
        "deleteWordForward": Deletion(unit: .word, isForward: true),
        "deleteToBeginningOfLine": Deletion(unit: .boundary, isForward: false),
        "deleteToBeginningOfParagraph": Deletion(unit: .boundary, isForward: false),
        "deleteToEndOfLine": Deletion(unit: .boundary, isForward: true),
        "deleteToEndOfParagraph": Deletion(unit: .boundary, isForward: true)
    ]

    private mutating func delete(_ deletion: Deletion) {
        let kind: EditHistory.Kind = deletion.isForward ? .forwardDeletion : .backwardDeletion
        if deletion.unit == .character {
            // 退格和向前删对选中的一段是一回事
            if selection.isRange { return delete(selection, .backwardDeletion, canJoin: true) }
            let caret = selection.extent
            let boundaries = GraphemeBoundaries(text)
            let target = deletion.isForward ? boundaries.next(after: caret) : boundaries.backspaceTarget(before: caret)
            return delete(Selection(base: caret, extent: target), kind, canJoin: true)
        }
        if selection.isRange { return kill(selection, kind, staysOpen: false) }
        let caret = selection.extent
        var target = target(of: Movement(unit: deletion.unit, isForward: deletion.isForward), from: caret)
        if target == caret { target = self.target(of: Movement(unit: .character, isForward: deletion.isForward), from: caret) }
        kill(Selection(base: caret, extent: target), kind, staysOpen: true)
    }

    /// 删掉的文字进剪切缓冲，Ctrl+Y 能贴回来
    private mutating func kill(_ range: Selection, _ kind: EditHistory.Kind, staysOpen: Bool = false) {
        guard range.isRange else { return }
        var ring = killRing
        ring.append(text[range.range])
        delete(range, kind, canJoin: false, staysOpen: staysOpen)
        killRing = ring                                  // 删除本身挪了插入点，但不打断连着剪的这一串
    }

    private mutating func yank() {
        guard !killRing.text.isEmpty else { return }
        type(killRing.text)
    }

    /// 交换插入点两边的字；在末尾时交换最后两个。有一个不止一个码元（emoji、带组合符的）就不动，浏览器也不换
    private mutating func transpose() {
        guard !selection.isRange else { return }
        let characters = GraphemeBoundaries(text)
        let end = characters.next(after: selection.extent), middle = characters.previous(before: end)
        guard middle > 0 else { return }
        let start = characters.previous(before: middle)
        guard end - start == 2 else { return }
        let pair = Array(text[start..<end])
        select(Selection(base: start, extent: end))
        type(pair.reversed())
    }
}
