/// 查找框的撤销记录。
///
/// 整个页面只有一份：在终端里打的字也占一步，只是撤销它不会改什么（字早就发给程序了），键盘回到终端而已。
/// 连着的打字、连着的退格各算一步，规则照 Blink 的 typing_command.cc。
struct EditHistory {
    struct State: Equatable {
        var text: [UInt16]
        var selection: TextFieldModel.Selection
    }

    enum Kind { case insertion, backwardDeletion, forwardDeletion }

    private struct Step {
        var before: State
        var after: State
        let openedBy: Kind
        var last: Kind
    }

    private enum Entry {
        case field(Step)
        /// 之后内容被程序直接换掉了（粘贴、选中一段再按 Cmd+F），对不上了
        case stale(Step)
        /// 在终端里打的一个字
        case terminal
    }

    /// 和 Blink 的 kMaximumUndoStackDepth 一样
    private static let maximumDepth = 1000

    private var done: [Entry] = []
    private var undone: [Entry] = []
    /// 最后一步还能接着往里并
    private var isOpen = false

    // MARK: 记录

    /// `canJoin`：能不能并进还开着的那一步。`before.selection` 是撤销之后该处于的选区，
    /// 删除操作传被删掉的那一段：撤销后它处于选中状态，和 mac 上别的文本框一样
    mutating func record(_ kind: Kind, canJoin: Bool = true, staysOpen: Bool = true, from before: State, to after: State) {
        if isOpen, canJoin, case .field(var step)? = done.last, kind != .backwardDeletion || step.last == .backwardDeletion {
            if kind != .insertion, step.openedBy == kind { step.before.selection = Self.joined(step.before.selection, before.selection, kind) }
            step.after = after
            step.last = kind
            done[done.count - 1] = .field(step)
        } else {
            push(.field(Step(before: before, after: after, openedBy: kind, last: kind)))
        }
        isOpen = staysOpen
    }

    mutating func noteTerminalTyping() {
        push(.terminal)
        isOpen = false
    }

    private mutating func push(_ entry: Entry) {
        if done.count == Self.maximumDepth { done.removeFirst() }
        done.append(entry)
        undone.removeAll()
    }

    /// 连着删掉的几段，撤销后合成一段选中
    private static func joined(_ earlier: TextFieldModel.Selection, _ latest: TextFieldModel.Selection, _ kind: Kind) -> TextFieldModel.Selection {
        guard earlier.isRange else { return latest }
        if kind == .backwardDeletion {
            return latest.base == earlier.start ? .init(base: earlier.end, extent: latest.extent) : latest
        }
        // 从最开头往后删时 Blink 认不出它们是连着的，撤销后只选中最后删的那个字
        guard latest.start == earlier.start, latest.start > 0 else { return latest }
        return .init(base: earlier.start, extent: earlier.end + latest.end - latest.start)
    }

    /// 挪了插入点、查找计数变了之后，再打的字另算一步
    mutating func closeStep() { isOpen = false }

    /// 内容被程序直接换掉了：之前记的步骤都对不上，撤销时只是被消耗掉
    mutating func contentReplaced() {
        func expired(_ entry: Entry) -> Entry { if case .field(let step) = entry { return .stale(step) } else { return entry } }
        done = done.map(expired)
        undone = undone.map(expired)
        isOpen = false
    }

    // MARK: 撤销和重做

    /// 消耗掉一步之后怎么样
    enum Outcome {
        /// 查找框回到这个样子。nil 的那一项对不上了，不动
        case field(text: [UInt16]?, selection: TextFieldModel.Selection?)
        /// 键盘回到终端
        case terminal
        case nothing
    }

    /// nil：没有可撤销的
    mutating func undo() -> Outcome? {
        guard let entry = done.popLast() else { return nil }
        undone.append(entry)
        isOpen = false
        switch entry {
        case .field(let step): return .field(text: step.before.text, selection: step.before.selection)
        case .stale(let step): return Self.stale(step.before)
        case .terminal: return .terminal
        }
    }

    mutating func redo() -> Outcome? {
        guard let entry = undone.popLast() else { return nil }
        done.append(entry)
        isOpen = false
        switch entry {
        case .field(let step): return .field(text: step.after.text, selection: step.after.selection)
        case .stale(let step): return Self.stale(step.after)
        case .terminal: return .nothing
        }
    }

    /// 当时框是空的话，插入点还回得去：就在最前面
    private static func stale(_ state: State) -> Outcome { .field(text: nil, selection: state.text.isEmpty ? .init(caret: 0) : nil) }
}
