import Basics
import CICU
import CoreGraphics

/// 同一个字体面画的一截文字。几个数组一一对应，按画出来的先后（从左到右）排
public struct ShapedRun {
    public let face: FontFace
    /// 在传进来的文字里的范围（UTF-16 下标）
    public let start: Int
    public let end: Int
    public internal(set) var glyphs: [CGGlyph] = []
    /// 前进宽度，含字距；16.16 定点的设备像素。逐个累加的误差会影响折行点，所以不换成浮点
    public internal(set) var advances: [Int32] = []
    /// 每个字形属于哪个字符（UTF-16 下标）：从左到右的文字里递增，从右到左的递减
    public internal(set) var characters: [Int32] = []
    /// 在这个字形前面断开、两边各自重新整形，结果和不断开一样
    public internal(set) var safeToBreak: [Bool] = []
    /// 画的时候相对笔位置的偏移（设备像素，y 向下）；空数组 = 全都不偏
    public internal(set) var offsets: [CGVector] = []
    /// Blink 每截各存一个单精度宽度再相加，照做才能在 1/64 像素的边界上取整一致
    public internal(set) var width: Float = 0

    /// 字母连写的文种不加字距
    let isCursive: Bool

    init(face: FontFace, start: Int, end: Int, isCursive: Bool = false) {
        self.face = face
        self.start = start
        self.end = end
        self.isCursive = isCursive
    }
}

/// 一段文字整形后的结果（对应 Blink 的 ShapeResult）。所有字符下标都是传进来的那份文字里的 UTF-16 下标
public struct ShapeResult {
    public let start: Int
    public let end: Int
    public let isRightToLeft: Bool
    /// 从左到右的顺序，不是文字的逻辑顺序
    public internal(set) var runs: [ShapedRun] = []
    /// 总宽，设备像素
    public internal(set) var width: Float = 0

    init(start: Int, end: Int, isRightToLeft: Bool) {
        self.start = start
        self.end = end
        self.isRightToLeft = isRightToLeft
    }

    /// 排版用的宽度：向上取整到 1/64 设备像素，不为负
    public var snappedWidth: LayoutUnit { max(LayoutUnit.ceil(Double(width)), .zero) }

    // MARK: 插入点

    /// 下标落在一个字素中间时算到哪一头
    public enum MidCluster { case start, end }

    /// `offset` 前面那个插入点离左边多远（设备像素）。`text` 是整形时传进来的那份文字
    public func caretPosition(_ offset: Int, in text: [UInt16], midCluster: MidCluster = .start) -> Float {
        guard offset < end else { return isRightToLeft ? 0 : width }
        var x: Float = 0
        for run in runs {
            if offset >= run.start && offset < run.end {
                var graphemes = GraphemeIndex(text, run.start..<run.end)
                guard let cluster = clusters(of: run).first(where: { $0.first <= offset && offset < $0.last }) else { return x }
                return x + position(offset, in: cluster, &graphemes, midCluster)
            }
            x += run.width
        }
        return x
    }

    /// 一次算出 start...end 每个下标的插入点
    public func caretPositions(in text: [UInt16], midCluster: MidCluster = .start) -> [Float] {
        var positions = [Float](repeating: 0, count: end - start + 1)
        var x: Float = 0
        for run in runs {
            var graphemes = GraphemeIndex(text, run.start..<run.end)
            for cluster in clusters(of: run) {
                for offset in cluster.first..<cluster.last { positions[offset - start] = x + position(offset, in: cluster, &graphemes, midCluster) }
            }
            x += run.width
        }
        positions[end - start] = isRightToLeft ? 0 : width
        return positions
    }

    /// 共用同一批字形的几个字符，和这批字形占的位置
    private struct Cluster {
        var first: Int
        var last: Int
        var origin: Int64
        var advance: Int64
    }

    private func clusters(of run: ShapedRun) -> [Cluster] {
        var clusters: [Cluster] = []
        clusters.reserveCapacity(run.glyphs.count)
        var origin: Int64 = 0
        for (character, advance) in zip(run.characters, run.advances) {
            let character = Int(character)
            if let last = clusters.last, last.first == character {
                clusters[clusters.count - 1].advance += Int64(advance)
            } else {
                // 从左到右时先假定盖到末尾，等下一批字形来了再截短；从右到左时后面那批的开头就是这批的结尾
                let end = isRightToLeft ? clusters.last?.first ?? run.end : run.end
                if !isRightToLeft, !clusters.isEmpty { clusters[clusters.count - 1].last = character }
                clusters.append(Cluster(first: character, last: end, origin: origin, advance: Int64(advance)))
            }
            origin += Int64(advance)
        }
        return clusters
    }

    /// 一批字形可能盖着好几个字素（连字），这时按字素平分它的宽度
    private func position(_ offset: Int, in cluster: Cluster, _ graphemes: inout GraphemeIndex, _ midCluster: MidCluster) -> Float {
        var origin = cluster.origin, advance = cluster.advance, isAtStart = offset == cluster.first
        if cluster.last - cluster.first > 1 {
            let count = graphemes.count(cluster.first, cluster.last)
            if count > 1 {
                let before = graphemes.count(cluster.first, offset + 1) - 1
                isAtStart = graphemes.isStart(offset)
                advance /= Int64(count)
                origin += advance * Int64(isRightToLeft ? count - before - 1 : before)
            }
        }
        if midCluster == .end && !isAtStart { origin += isRightToLeft ? -advance : advance }
        // 从右到左的字符，插入点在字形右边
        if isRightToLeft { origin += advance }
        return Float(origin) / 65536
    }
}

/// 一截文字里每个字符属于第几个字素。多数文字一个字符一个字形，用不着，所以真要用时才去切
private struct GraphemeIndex {
    private let text: [UInt16]
    private let range: Range<Int>
    private lazy var ordinals = GraphemeIndex.ordinals(text, range)

    init(_ text: [UInt16], _ range: Range<Int>) {
        self.text = text
        self.range = range
    }

    /// [from, to) 里有几个字素
    mutating func count(_ from: Int, _ to: Int) -> Int { Int(ordinals[to - 1 - range.lowerBound] - ordinals[from - range.lowerBound]) + 1 }

    mutating func isStart(_ offset: Int) -> Bool {
        let index = offset - range.lowerBound
        return index == 0 || ordinals[index] != ordinals[index - 1]
    }

    private static func ordinals(_ text: [UInt16], _ range: Range<Int>) -> [Int32] {
        var ordinals = [Int32](repeating: 0, count: range.count)
        text.withUnsafeBufferPointer { buffer in
            var status: Int32 = 0
            guard let base = buffer.baseAddress,
                  let iterator = ubrk_open(Int32(UBRK_CHARACTER), nil, base + range.lowerBound, Int32(range.count), &status) else { return }
            defer { ubrk_close(iterator) }
            var start = 0, ordinal: Int32 = 0
            while case let boundary = ubrk_next(iterator), boundary != Int32(UBRK_DONE) {
                for i in start..<Int(boundary) { ordinals[i] = ordinal }
                start = Int(boundary)
                ordinal += 1
            }
        }
        return ordinals
    }
}
