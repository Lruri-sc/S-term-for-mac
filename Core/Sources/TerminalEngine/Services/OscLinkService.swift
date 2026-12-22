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
        var lines: [Marker] = []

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
        return entry.id
    }

    func addLineToLink(_ linkId: Int, _ y: Int) {
        guard let entry = dataByLinkId[linkId], entry.lines.allSatisfy({ $0.line != y }) else { return }
        addMarker(to: entry, y)
    }

    func getLinkData(_ linkId: Int) -> OscLinkData? {
        dataByLinkId[linkId]?.data
    }

    private func addMarker(to entry: Entry, _ y: Int) {
        let marker = bufferService.buffer.addMarker(y)
        entry.lines.append(marker)
        marker.onDispose = { [weak self, weak entry, weak marker] in
            guard let self, let entry, let marker else { return }
            self.removeMarkerFromLink(entry, marker)
        }
    }

    private func removeMarkerFromLink(_ entry: Entry, _ marker: Marker) {
        entry.lines.removeAll { $0 === marker }
        if entry.lines.isEmpty {
            if let id = entry.data.id {
                entriesWithId[entryIdKey(id, entry.data.uri)] = nil
            }
            dataByLinkId[entry.id] = nil
        }
    }

    private func entryIdKey(_ id: [UInt16], _ uri: [UInt16]) -> [UInt16] {
        id + Array(";;".utf16) + uri
    }
}
