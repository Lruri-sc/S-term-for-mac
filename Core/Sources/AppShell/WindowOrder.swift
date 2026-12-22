/// 窗口的枚举顺序，和 Electron 的 `BrowserWindow.getAllWindows()` 一致。
///
/// 没有窗口在前时，菜单命令发给第一个、新窗口从最后一个错开，所以这个顺序是看得见的行为。
/// Electron 直接遍历一个 `std::unordered_map<int32_t, …>`，先后由 libc++ 的哈希桶决定：
/// 大体是新开的在前，但编号和某个还开着的窗口落进同一个桶时，会排到那个窗口前面而不是最前面。
struct WindowOrder {
    private(set) var ids: [Int] = []
    private var bucketCount = 0

    mutating func insert(_ id: Int) {
        if ids.count + 1 > bucketCount {
            grow(to: max(2 * bucketCount + 1, ids.count + 1))
        }
        ids.insert(id, at: startOfBucket(of: id, in: ids) ?? 0)
    }

    /// 桶只增不减，关掉窗口不会缩回去。
    mutating func remove(_ id: Int) {
        ids.removeAll { $0 == id }
    }

    /// 扩桶时按原来的先后重新归桶；新的桶数下撞到一起的编号要挪到一处。
    private mutating func grow(to minimum: Int) {
        bucketCount = Self.nextPrime(from: minimum)
        var regrouped: [Int] = []
        for id in ids {
            if let last = regrouped.last, last % bucketCount == id % bucketCount {
                regrouped.append(id)
            } else {
                regrouped.insert(id, at: startOfBucket(of: id, in: regrouped) ?? regrouped.count)
            }
        }
        ids = regrouped
    }

    private func startOfBucket(of id: Int, in list: [Int]) -> Int? {
        list.firstIndex { $0 % bucketCount == id % bucketCount }
    }

    private static func nextPrime(from number: Int) -> Int {
        var candidate = max(number, 2)
        while (2..<candidate).contains(where: { candidate % $0 == 0 }) {
            candidate += 1
        }
        return candidate
    }
}
