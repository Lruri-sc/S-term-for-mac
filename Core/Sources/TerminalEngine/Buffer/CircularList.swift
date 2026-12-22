/// 定长环形表（CircularList）：装满之后再 push 就从头上顶掉一个。
///
/// `get` / `set` 不检查下标是否小于 length，只做取模，和原版一样；pop、trimStart、缩短 length
/// 之后旧元素也留在槽里。引擎里有几条路径会读到这些"越界"的槽，所以不能顺手清掉。
public final class CircularList<T> {
    /// 槽位，没放过东西的是 nil。不用数组：滚动时每行要读写好几次，数组的独占和唯一性检查比活儿本身还贵
    private var slots: UnsafeMutablePointer<T?>
    /// 分配了多少个槽。只到用过的最大下标：原版是稀疏数组，照 maxLength 一次分配会在回滚很大时浪费内存
    private var slotCount = 0
    private var startIndex = 0
    private var maxLengthValue: Int
    private var lengthValue = 0

    /// 从头上丢掉了几个
    var onTrim: ((Int) -> Void)?
    /// (下标, 个数)
    var onInsert: ((Int, Int) -> Void)?
    /// (下标, 个数)
    var onDelete: ((Int, Int) -> Void)?

    init(_ maxLength: Int) {
        maxLengthValue = maxLength
        slots = .allocate(capacity: 0)
    }

    deinit {
        slots.deinitialize(count: slotCount)
        slots.deallocate()
    }

    /// 最多能装多少个
    public internal(set) var maxLength: Int {
        get { maxLengthValue }
        set {
            if maxLengthValue == newValue { return }
            let kept = (0..<min(newValue, lengthValue)).map(get)
            maxLengthValue = newValue
            startIndex = 0
            reallocate(kept.count)
            for (slot, value) in kept.enumerated() {
                slots[slot] = value
            }
        }
    }

    /// 元素个数
    public internal(set) var length: Int {
        get { lengthValue }
        set {
            if newValue > lengthValue {
                // 这里的下标没有取模，原版如此；调用方随后会把每个位置都重新填一遍
                for i in lengthValue..<newValue {
                    store(i, nil)
                }
            }
            lengthValue = newValue
        }
    }

    /// 按下标取
    public func get(_ index: Int) -> T? {
        let slot = getCyclicIndex(index)
        return slot >= 0 && slot < slotCount ? slots[slot] : nil
    }

    /// 按下标放
    public func set(_ index: Int, _ value: T?) {
        store(getCyclicIndex(index), value)
    }

    func push(_ value: T) {
        store(getCyclicIndex(lengthValue), value)
        if lengthValue == maxLengthValue {
            startIndex = (startIndex + 1) % maxLengthValue
            onTrim?(1)
        } else {
            lengthValue += 1
        }
    }

    /// 装满时用：转一格，把顶掉的那个元素交出来重用
    func recycle() -> T? {
        startIndex = (startIndex + 1) % maxLengthValue
        onTrim?(1)
        return get(lengthValue - 1)
    }

    var isFull: Bool { lengthValue == maxLengthValue }

    @discardableResult
    func pop() -> T? {
        lengthValue -= 1
        return get(lengthValue)
    }

    /// 先删后插。插完超长的话从头上裁
    func splice(_ start: Int, _ deleteCount: Int, _ items: T...) {
        if deleteCount != 0 {
            var i = start
            while i < lengthValue - deleteCount {
                set(i, get(i + deleteCount))
                i += 1
            }
            lengthValue -= deleteCount
            onDelete?(start, deleteCount)
        }

        if items.isEmpty { return }
        var i = lengthValue - 1
        while i >= start {
            set(i + items.count, get(i))
            i -= 1
        }
        for (offset, item) in items.enumerated() {
            set(start + offset, item)
        }
        onInsert?(start, items.count)

        if lengthValue + items.count > maxLengthValue {
            let countToTrim = lengthValue + items.count - maxLengthValue
            startIndex += countToTrim
            lengthValue = maxLengthValue
            onTrim?(countToTrim)
        } else {
            lengthValue += items.count
        }
    }

    func trimStart(_ count: Int) {
        let count = min(count, lengthValue)
        startIndex += count
        lengthValue -= count
        onTrim?(count)
    }

    /// 整段平移 offset 格，不发插入 / 删除事件
    func shiftElements(_ start: Int, _ count: Int, _ offset: Int) {
        // 原版对非法的 start 抛异常；按现有调用方式走不到，走到了也只是不动
        if count <= 0 || start < 0 || start >= lengthValue || start + offset < 0 { return }

        if offset > 0 {
            for i in (0..<count).reversed() {
                set(start + i + offset, get(start + i))
            }
            let expandListBy = start + count + offset - lengthValue
            if expandListBy > 0 {
                lengthValue += expandListBy
                while lengthValue > maxLengthValue {
                    lengthValue -= 1
                    startIndex += 1
                    onTrim?(1)
                }
            }
        } else {
            for i in 0..<count {
                set(start + i + offset, get(start + i))
            }
        }
    }

    @inline(__always)
    private func getCyclicIndex(_ index: Int) -> Int {
        (startIndex + index) % maxLengthValue
    }

    private func store(_ slot: Int, _ value: T?) {
        guard slot >= 0 else { return }
        if slot >= slotCount {
            reallocate(max(slot + 1, min(slotCount * 2, maxLengthValue)))
        }
        slots[slot] = value
    }

    /// 换一块 count 个槽的内存，放得下的照搬
    private func reallocate(_ count: Int) {
        let kept = min(count, slotCount)
        let newSlots = UnsafeMutablePointer<T?>.allocate(capacity: count)
        newSlots.moveInitialize(from: slots, count: kept)
        (newSlots + kept).initialize(repeating: nil, count: count - kept)
        (slots + kept).deinitialize(count: slotCount - kept)
        slots.deallocate()
        slots = newSlots
        slotCount = count
    }
}
