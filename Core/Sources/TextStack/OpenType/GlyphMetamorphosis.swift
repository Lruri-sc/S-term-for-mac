/// morx：苹果字体的字形替换（连字、上下文形态、重排、插入）
final class GlyphMetamorphosis {
    private struct Feature {
        let type: Int, setting: Int
        let enable: Int, disable: Int
    }

    private struct Chain {
        let defaultFlags: Int
        let features: [Feature]
        let subtables: [Subtable]
    }

    private final class Subtable {
        let kind: Int
        let coverage: Int
        let flags: Int
        let body: FontData
        let machine: AppleStateTable?
        let lookup: AppleLookup?
        let substitutions: [AppleLookup]

        init(kind: Int, coverage: Int, flags: Int, body: FontData, glyphCount: Int) {
            self.kind = kind
            self.coverage = coverage
            self.flags = flags
            self.body = body
            let entryDataSizes = [0: 0, 1: 4, 2: 2, 5: 4]
            machine = entryDataSizes[kind].map { AppleStateTable(body, isExtended: true, entryDataSize: $0, glyphCount: glyphCount) }
            lookup = kind == 4 ? AppleLookup(body, glyphCount: glyphCount) : nil
            guard kind == 1 else {
                substitutions = []
                return
            }
            // 没有单独的个数字段：第一个子表的偏移就是偏移数组的末尾
            let list = body.table32(16)
            var tables: [AppleLookup] = [], end = Int.max, i = 0
            while i * 4 < min(end, list.count) {
                let offset = list.u32(i * 4)
                if offset > 0 { end = min(end, offset) }
                tables.append(AppleLookup(offset == 0 ? .empty : list.from(offset), glyphCount: glyphCount))
                i += 1
            }
            substitutions = tables
        }
    }

    private let chains: [Chain]
    /// 字体在 feat 表里登记过的特性类型
    private let exposedTypes: Set<Int>

    init?(morx: FontData, features feat: FontData, glyphCount: Int) {
        guard morx.u16(0) >= 1 else { return nil }
        var chains: [Chain] = []
        var chainStart = 8
        for _ in 0..<morx.u32(4) {
            let chain = morx.from(chainStart)
            let featureCount = chain.u32(8)
            var subtableStart = 16 + featureCount * 12
            var subtables: [Subtable] = []
            for _ in 0..<chain.u32(12) {
                let length = chain.u32(subtableStart), coverage = chain.u32(subtableStart + 4)
                guard length > 12 else { break }
                subtables.append(Subtable(
                    kind: coverage & 0xFF, coverage: coverage >> 24, flags: chain.u32(subtableStart + 8),
                    body: chain.from(subtableStart + 12, length: length - 12), glyphCount: glyphCount))
                subtableStart += length
            }
            // 坏字体写的个数不可信，别超过装得下的
            let features = (0..<min(featureCount, chain.count / 12)).map { i -> Feature in
                let record = 16 + i * 12
                return Feature(type: chain.u16(record), setting: chain.u16(record + 2), enable: chain.u32(record + 4), disable: chain.u32(record + 8))
            }
            chains.append(Chain(defaultFlags: chain.u32(0), features: features, subtables: subtables))
            guard chain.u32(4) > 0 else { break }
            chainStart += chain.u32(4)
        }
        self.chains = chains
        exposedTypes = Set((0..<feat.u16(4)).filter { feat.u16(12 + $0 * 12 + 2) > 0 }.map { feat.u16(12 + $0 * 12) })
    }

    // MARK: 特性开关

    private enum Coverage {
        static let vertical = 0x80, backwards = 0x40, allDirections = 0x20, logical = 0x10
    }

    /// OpenType 特性对应的 AAT 类型与开 / 关取值（只列得到请求的几个）
    private static let settings: [UInt32: (type: Int, on: Int, off: Int)] = [
        tag("liga"): (1, 2, 3), tag("clig"): (1, 18, 19), tag("calt"): (36, 0, 1), tag("halt"): (22, 6, 7)
    ]

    /// 每条链里哪些子表要跑
    func chainFlags(for features: [FeatureSetting]) -> [Int] {
        var requested: Set<[Int]> = []
        for feature in features where feature.range == nil {
            guard let mapping = GlyphMetamorphosis.settings[feature.tag], exposedTypes.contains(mapping.type) else { continue }
            requested.insert([mapping.type, feature.value != 0 ? mapping.on : mapping.off])
        }
        return chains.map { chain in
            chain.features.reduce(chain.defaultFlags) { flags, feature in
                requested.contains([feature.type, feature.setting]) ? flags & feature.disable | feature.enable : flags
            }
        }
    }

    // MARK: 替换

    func apply(to buffer: ShapingBuffer, definitions: GlyphDefinitions, chainFlags: [Int]) {
        for (chain, flags) in zip(chains, chainFlags) {
            for subtable in chain.subtables where flags & subtable.flags != 0 {
                let coverage = subtable.coverage
                if coverage & Coverage.allDirections == 0, coverage & Coverage.vertical != 0 { continue }
                let isBackwards = coverage & Coverage.backwards != 0
                let needsReverse = coverage & Coverage.logical != 0 ? isBackwards : isBackwards != buffer.isRightToLeft
                if needsReverse { buffer.reverse() }
                let pass = MetamorphosisPass(buffer: buffer, definitions: definitions)
                switch subtable.kind {
                case 0: pass.rearrange(subtable.machine)
                case 1: pass.substituteInContext(subtable.machine, subtable.substitutions)
                case 2: pass.ligate(subtable.machine, subtable.body)
                case 4: pass.substitute(subtable.lookup)
                case 5: pass.insert(subtable.machine, subtable.body)
                default: break
                }
                if needsReverse { buffer.reverse() }
            }
        }
    }
}

/// 跑一张 morx 子表
private struct MetamorphosisPass {
    let buffer: ShapingBuffer
    let definitions: GlyphDefinitions

    private static let setMark = 0x8000

    private func replaceInPlace(_ i: Int, with glyph: UInt32) {
        buffer.info[i].codepoint = glyph
        refreshClass(&buffer.info[i], glyph)
    }

    private func refreshClass(_ info: inout GlyphInfo, _ glyph: UInt32) {
        if glyph == ShapingBuffer.deletedGlyph {
            info.markAATDeleted()
        } else if definitions.hasGlyphClasses {
            info.glyphProperties = definitions.properties(of: glyph)
        }
    }

    private func replaceCurrent(with glyph: UInt32) {
        refreshClass(&buffer.info[buffer.index], glyph)
        buffer.replaceGlyph(glyph)
    }

    // MARK: 0 重排

    /// 每个动作码：从头搬几个、从尾搬几个到对侧（3 = 搬两个并互换）
    private static let moves = [
        0x00, 0x10, 0x01, 0x11, 0x20, 0x30, 0x02, 0x03, 0x12, 0x13, 0x21, 0x31, 0x22, 0x32, 0x23, 0x33
    ]

    func rearrange(_ machine: AppleStateTable?) {
        guard let machine else { return }
        var start = 0, end = 0
        machine.drive(buffer, isActionable: { $0.flags & 0xF != 0 }, transition: { entry in
            if entry.flags & MetamorphosisPass.setMark != 0 { start = buffer.index }
            if entry.flags & 0x2000 != 0 { end = min(buffer.index + 1, buffer.count) }
            let move = MetamorphosisPass.moves[entry.flags & 0xF]
            let left = min(2, move >> 4), right = min(2, move & 0xF)
            guard move != 0, start < end, end - start >= left + right, end - start <= LookupContext.maximumContextLength else { return }
            buffer.mergeClusters(start, min(buffer.index + 1, buffer.count))
            buffer.mergeClusters(start, end)
            var head = (0..<left).map { buffer.info[start + $0] }
            var tail = (0..<right).map { buffer.info[end - right + $0] }
            let middle = (start + left..<end - right).map { buffer.info[$0] }
            if move >> 4 == 3 { head.reverse() }
            if move & 0xF == 3 { tail.reverse() }
            for (i, glyph) in (tail + middle + head).enumerated() { buffer.info[start + i] = glyph }
        })
    }

    // MARK: 1 上下文替换

    func substituteInContext(_ machine: AppleStateTable?, _ substitutions: [AppleLookup]) {
        guard let machine else { return }
        var mark = 0, hasMark = false
        func replacement(_ list: Int, _ glyph: UInt32) -> UInt32? {
            guard list != 0xFFFF, list < substitutions.count else { return nil }
            return substitutions[list].value(glyph).map { UInt32($0) }
        }
        machine.drive(buffer, isActionable: { machine.value($0, 0) != 0xFFFF || machine.value($0, 1) != 0xFFFF }, transition: { entry in
            // 没设过标记时，CoreText 在文末两种替换都不做
            if buffer.index == buffer.count, !hasMark { return }
            if let glyph = replacement(machine.value(entry, 0), buffer.info[mark].codepoint) {
                buffer.markUnsafeToBreak(mark, min(buffer.index + 1, buffer.count))
                replaceInPlace(mark, with: glyph)
            }
            let current = min(buffer.index, buffer.count - 1)
            if let glyph = replacement(machine.value(entry, 1), buffer.info[current].codepoint) { replaceInPlace(current, with: glyph) }
            if entry.flags & MetamorphosisPass.setMark != 0 {
                hasMark = true
                mark = buffer.index
            }
        })
    }

    // MARK: 2 连字

    func ligate(_ machine: AppleStateTable?, _ body: FontData) {
        guard let machine else { return }
        let actions = body.u32(16), components = body.u32(20), ligatures = body.u32(24)
        var stack = [Int](repeating: 0, count: 64)
        var depth = 0
        func slot(_ i: Int) -> Int { i % 64 }
        buffer.clearOutput()
        machine.drive(buffer, isActionable: { $0.flags & 0x2000 != 0 }, transition: { entry in
            if entry.flags & MetamorphosisPass.setMark != 0 {
                if depth > 0, stack[slot(depth - 1)] == buffer.outCount { depth -= 1 }
                stack[slot(depth)] = buffer.outCount
                depth += 1
            }
            guard entry.flags & 0x2000 != 0, depth > 0, buffer.index < buffer.count else { return }
            let end = buffer.outCount
            var cursor = depth, action = actions + machine.value(entry, 0) * 4, ligature = 0, isLast = false
            repeat {
                guard cursor > 0 else {
                    depth = 0
                    break
                }
                cursor -= 1
                buffer.move(to: stack[slot(cursor)])
                let word = body.u32(action)
                guard action + 4 <= body.count else { break }
                isLast = word & 0x80000000 != 0
                let offset = word & 0x3FFFFFFF
                let signedOffset = offset & 0x20000000 != 0 ? offset - 0x40000000 : offset
                ligature += body.u16(components + (Int(buffer.current.codepoint) + signedOffset) * 2)
                if isLast || word & 0x40000000 != 0 {
                    replaceCurrent(with: UInt32(body.u16(ligatures + ligature * 2)))
                    let ligatureEnd = stack[slot(depth - 1)] + 1
                    while depth - 1 > cursor {
                        depth -= 1
                        buffer.move(to: stack[slot(depth)])
                        replaceCurrent(with: ShapingBuffer.deletedGlyph)
                    }
                    buffer.move(to: ligatureEnd)
                    buffer.mergeOutClusters(stack[slot(cursor)], buffer.outCount)
                }
                action += 4
            } while !isLast
            buffer.move(to: end)
        })
        buffer.sync()
    }

    // MARK: 4 逐字替换

    func substitute(_ lookup: AppleLookup?) {
        guard let lookup else { return }
        for i in 0..<buffer.count {
            if let glyph = lookup.value(buffer.info[i].codepoint) { replaceInPlace(i, with: UInt32(glyph)) }
        }
    }

    // MARK: 5 插入

    func insert(_ machine: AppleStateTable?, _ body: FontData) {
        guard let machine else { return }
        let glyphs = body.u32(16)
        var mark = 0
        func output(_ first: Int, _ count: Int, before: Bool) {
            if !before, buffer.index < buffer.count { buffer.copyGlyph() }
            for i in 0..<count { buffer.outputGlyph(UInt32(body.u16(glyphs + (first + i) * 2))) }
            if !before, buffer.index < buffer.count { buffer.skipGlyph() }
        }
        buffer.clearOutput()
        machine.drive(buffer, isActionable: {
            $0.flags & 0x3FF != 0 && (machine.value($0, 0) != 0xFFFF || machine.value($0, 1) != 0xFFFF)
        }, transition: { entry in
            let position = buffer.outCount
            let marked = machine.value(entry, 1)
            if marked != 0xFFFF {
                let count = entry.flags & 0x1F
                guard buffer.hasRoom(for: count) else { return }
                buffer.move(to: mark)
                output(marked, count, before: entry.flags & 0x0400 != 0)
                buffer.move(to: position + count)
                buffer.markUnsafeToBreakFromOutput(mark, min(buffer.index + 1, buffer.count))
            }
            if entry.flags & MetamorphosisPass.setMark != 0 { mark = position }
            let current = machine.value(entry, 0)
            if current != 0xFFFF {
                let count = entry.flags >> 5 & 0x1F
                guard buffer.hasRoom(for: count) else { return }
                let end = buffer.outCount
                output(current, count, before: entry.flags & 0x0800 != 0)
                // 停在原地时，刚插进去的字形还要再过一遍状态机
                buffer.move(to: entry.staysPut ? end : end + count)
            }
        })
        buffer.sync()
    }
}

extension GlyphInfo {
    mutating func markAATDeleted() {
        category = GeneralCategory.format
        unicodeProperties |= UnicodeBits.aatDeleted | UnicodeBits.hidden
    }
}
