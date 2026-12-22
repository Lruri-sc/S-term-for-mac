import Raster

/// 一块画面里还没补画的部分。终端的脏区基本是一条条整行，所以只做简单合并，不求最少。
struct DirtyRegion {
    private(set) var rects: [PixelRect] = []
    private static let maximumCount = 48

    var isEmpty: Bool { rects.isEmpty }
    var area: Int { rects.reduce(0) { $0 + Self.area($1) } }

    mutating func insert(_ rect: PixelRect) {
        guard !rect.isEmpty else { return }
        var merged = rect
        // 合起来不比分开画多出多少的就合成一块
        while let index = rects.firstIndex(where: { Self.isWorthMerging($0, merged) }) {
            merged = Self.union(rects.remove(at: index), merged)
        }
        rects.append(merged)
        if rects.count > Self.maximumCount { rects = [rects.reduce(rects[0], Self.union)] }
    }

    mutating func removeAll() { rects.removeAll(keepingCapacity: true) }

    private static func isWorthMerging(_ a: PixelRect, _ b: PixelRect) -> Bool {
        area(union(a, b)) <= area(a) + area(b)
    }

    private static func union(_ a: PixelRect, _ b: PixelRect) -> PixelRect {
        PixelRect(left: min(a.x, b.x), top: min(a.y, b.y), right: max(a.right, b.right), bottom: max(a.bottom, b.bottom))
    }

    private static func area(_ rect: PixelRect) -> Int { rect.width * rect.height }
}
