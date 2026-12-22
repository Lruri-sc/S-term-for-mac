/// 自定义序列处理函数的登记表。同一个标识可以登记多个，后登记的先问，返回 true 就到此为止。
final class HandlerList<Handler> {
    private struct Entry {
        let ident: UInt32
        var handlers: [(id: Int, handler: Handler)]
    }

    /// 登记的标识没几个，每条序列都要查一次，顺着找比散列快
    private var entries: [Entry] = []
    private var nextId = 0

    func register(_ ident: UInt32, _ handler: Handler) -> HandlerRegistration {
        let id = nextId
        nextId += 1
        if let index = indexOf(ident) {
            entries[index].handlers.append((id, handler))
        } else {
            entries.append(Entry(ident: ident, handlers: [(id, handler)]))
        }
        return HandlerRegistration { [weak self] in
            guard let self, let index = self.indexOf(ident) else { return }
            self.entries[index].handlers.removeAll { $0.id == id }
        }
    }

    @inline(__always)
    func contains(_ ident: UInt32) -> Bool {
        guard let index = indexOf(ident) else { return false }
        return !entries[index].handlers.isEmpty
    }

    /// 依次交给登记的处理函数，返回有没有谁处理了
    func dispatch(_ ident: UInt32, _ call: (Handler) -> Bool) -> Bool {
        guard let index = indexOf(ident) else { return false }
        // 处理函数里可能登记或注销别的，所以每一步都看当前的列表
        var i = entries[index].handlers.count - 1
        while i >= 0 {
            if i < entries[index].handlers.count && call(entries[index].handlers[i].handler) { return true }
            i -= 1
        }
        return false
    }

    @inline(__always)
    private func indexOf(_ ident: UInt32) -> Int? {
        for index in entries.indices where entries[index].ident == ident {
            return index
        }
        return nil
    }
}

/// 一次登记，`dispose()` 之后不再调用
public struct HandlerRegistration {
    private let remove: () -> Void

    init(_ remove: @escaping () -> Void) {
        self.remove = remove
    }

    public func dispose() {
        remove()
    }
}
