/// 一条 OSC 8 链接。id 是序列里 `id=` 给的，不是内部编号
struct OscLinkData: Equatable {
    var id: [UInt16]?
    var uri: [UInt16]
}

/// OSC 8 链接登记处（OscLinkService）：格子里只存编号，地址存在这里。
/// 每条链接用行标记记着自己占了哪些行，这些行全没了就销号。
final class OscLinkService {
    private final class Entry {
        let id: Int
        let data: OscLinkData
        /// 还占着几行
        var lineCount = 0

        init(_ id: Int, _ data: OscLinkData) {
            self.id = id
            self.data = data
        }
    }

    private var nextId = 1
    /// 带 id= 的链接按 `id;;uri` 去重：同一条链接折成几段输出时共用一个编号
    private var entriesWithId: [[UInt16]: Entry] = [:]
    private var dataByLinkId: [Int: Entry] = [:]
    private let bufferService: BufferService
    /// 登记到这么多条就清一次
    private var sweepThreshold = OscLinkService.minimumSweepThreshold
    private static let minimumSweepThreshold = 4096

    init(_ bufferService: BufferService) {
        self.bufferService = bufferService
    }

    /// 在光标所在行登记一条链接，返回内部编号
    func registerLink(_ data: OscLinkData) -> Int {
        let buffer = bufferService.buffer
        let y = buffer.ybase + buffer.y
        let key = data.id.map { entryIdKey($0, data.uri) }

        if let key, let match = entriesWithId[key] {
            addLineToLink(match.id, y)
            return match.id
        }

        let entry = Entry(nextId, data)
        nextId += 1
        addMarker(to: entry, y)
        if let key {
            entriesWithId[key] = entry
        }
        dataByLinkId[entry.id] = entry
        if dataByLinkId.count > sweepThreshold { sweep(keeping: entry.id) }
        return entry.id
    }

    func addLineToLink(_ linkId: Int, _ y: Int) {
        guard !bufferService.buffer.markers.contains(y, link: linkId), let entry = dataByLinkId[linkId] else { return }
        addMarker(to: entry, y)
    }

    func getLinkData(_ linkId: Int) -> OscLinkData? {
        dataByLinkId[linkId]?.data
    }

    private func addMarker(to entry: Entry, _ y: Int) {
        entry.lineCount += 1
        bufferService.buffer.markers.add(y, link: entry.id) { [weak self] in
            entry.lineCount -= 1
            if entry.lineCount == 0 { self?.remove(entry) }
        }
    }

    private func remove(_ entry: Entry) {
        if let id = entry.data.id {
            entriesWithId[entryIdKey(id, entry.data.uri)] = nil
        }
        dataByLinkId[entry.id] = nil
    }

    /// 把哪一格都不再指着的链接销掉。格子被别的内容盖掉时没有谁来通知，程序在同一行上反复重画链接，
    /// 每画一遍就多登记一条，只要行还在就一直不销；复位换掉两个缓冲区时也是（原版只增不减）
    private func sweep(keeping current: Int) {
        let buffers = [bufferService.buffers.normal, bufferService.buffers.alt]
        var used: Set<Int> = [current]
        for buffer in buffers {
            for y in 0..<buffer.lines.length { buffer.lines.get(y)?.collectLinkIds(into: &used) }
        }
        for buffer in buffers { buffer.markers.removeAll { !used.contains($0) } }
        for entry in Array(dataByLinkId.values) where !used.contains(entry.id) { remove(entry) }
        sweepThreshold = max(Self.minimumSweepThreshold, dataByLinkId.count * 2)
    }

    private func entryIdKey(_ id: [UInt16], _ uri: [UInt16]) -> [UInt16] {
        id + Array(";;".utf16) + uri
    }
}
