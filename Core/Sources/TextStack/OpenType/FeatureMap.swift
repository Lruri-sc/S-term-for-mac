/// 调用方点名要的特性（对应 hb_feature_t）
struct FeatureSetting: Hashable {
    var tag: UInt32
    var value: UInt32
    /// 只作用于一段簇；nil 表示整段文字
    var range: Range<Int32>?
}

/// 按文种、语言和请求，把"开哪些特性"编译成分阶段的查找表清单 + 掩码（对应 hb_ot_map_t）
struct FeatureMap {
    struct Lookup {
        let index: Int
        var mask: UInt32
        var autoZWNJ: Bool
        var autoZWJ: Bool
        let isRandom: Bool
    }

    struct Feature {
        let tag: UInt32
        let indices: [Int?]
        let stages: [Int]
        let shift: UInt32
        let mask: UInt32
        let autoZWNJ: Bool
        let autoZWJ: Bool
        let isRandom: Bool
        /// 字体没有这个特性，但整形器有自己的兜底做法
        let needsFallback: Bool
        var oneMask: UInt32 { 1 << shift & mask }
    }

    static let globalBit: UInt32 = 1 << 31

    fileprivate(set) var globalMask = FeatureMap.globalBit
    fileprivate(set) var features: [Feature] = []
    /// [GSUB, GPOS] 各阶段要跑的查找表
    fileprivate(set) var stages: [[[Lookup]]] = [[], []]
    fileprivate(set) var scripts: [LayoutTable.ScriptChoice] = [.init(), .init()]

    func feature(_ tag: UInt32) -> Feature? { features.first { $0.tag == tag } }
    func mask(_ tag: UInt32) -> UInt32 { feature(tag)?.mask ?? 0 }
    func oneMask(_ tag: UInt32) -> UInt32 { feature(tag)?.oneMask ?? 0 }
}

struct FeatureMapBuilder {
    struct Flags: OptionSet {
        let rawValue: Int
        static let global = Flags(rawValue: 1)
        static let hasFallback = Flags(rawValue: 2)
        static let manualZWNJ = Flags(rawValue: 4)
        static let manualZWJ = Flags(rawValue: 8)
        static let random = Flags(rawValue: 16)
        static let globalManualJoiners: Flags = [.global, .manualZWNJ, .manualZWJ]
    }

    private struct Request {
        var tag: UInt32
        var sequence: Int
        var maximum: UInt32
        var standard: UInt32
        var flags: Flags
        var stages: [Int]
    }

    private var requests: [Request] = []
    private var currentStages = [0, 0]

    mutating func add(_ tag: UInt32, _ flags: Flags = [], value: UInt32 = 1) {
        requests.append(Request(
            tag: tag, sequence: requests.count, maximum: value, standard: flags.contains(.global) ? value : 0, flags: flags, stages: currentStages))
    }

    mutating func enable(_ tag: UInt32, _ flags: Flags = [], value: UInt32 = 1) { add(tag, flags.union(.global), value: value) }

    /// 前后的替换分两个阶段跑
    mutating func pauseSubstitution() { currentStages[0] += 1 }

    func compile(tables: [LayoutTable], scriptTags: [UInt32], languageTags: [UInt32], coordinates: [Int]) -> FeatureMap {
        var map = FeatureMap()
        let languages = tables.enumerated().map { index, table -> FontData in
            map.scripts[index] = table.selectScript(scriptTags)
            return table.selectLanguage(languageTags, in: map.scripts[index].table)
        }
        let required = zip(tables, languages).map { $0.requiredFeature(of: $1) }
        var requiredStages = [0, 0]

        var nextBit: UInt32 = 4   // 低 3 位归断行标志，再空一位
        for request in merged() {
            let isGlobalSwitch = request.flags.contains(.global) && request.maximum == 1
            let bits = isGlobalSwitch ? 0 : min(8, UInt32(32 - request.maximum.leadingZeroBitCount))
            guard request.maximum > 0, nextBit + bits < 31 else { continue }
            var indices: [Int?] = [nil, nil]
            for i in 0..<2 {
                if let feature = required[i], feature.tag == request.tag { requiredStages[i] = request.stages[i] }
                indices[i] = tables[i].feature(request.tag, in: languages[i])
            }
            let isFound = indices[0] != nil || indices[1] != nil
            guard isFound || request.flags.contains(.hasFallback) else { continue }
            let shift = isGlobalSwitch ? 31 : nextBit
            let mask = isGlobalSwitch ? FeatureMap.globalBit : (1 << (nextBit + bits)) - (1 << nextBit)
            if !isGlobalSwitch {
                nextBit += bits
                map.globalMask |= request.standard << shift & mask
            }
            map.features.append(FeatureMap.Feature(
                tag: request.tag, indices: indices, stages: request.stages, shift: shift, mask: mask,
                autoZWNJ: !request.flags.contains(.manualZWNJ), autoZWJ: !request.flags.contains(.manualZWJ),
                isRandom: request.flags.contains(.random), needsFallback: !isFound))
        }

        for (i, table) in tables.enumerated() {
            let variation = table.featureVariation(for: coordinates)
            map.stages[i] = (0...currentStages[i]).map { stage in
                var lookups: [FeatureMap.Lookup] = []
                func add(_ feature: Int, mask: UInt32, autoZWNJ: Bool, autoZWJ: Bool, isRandom: Bool) {
                    for index in table.lookupIndices(ofFeature: feature, variation: variation) where index < table.lookupCount {
                        lookups.append(.init(index: index, mask: mask, autoZWNJ: autoZWNJ, autoZWJ: autoZWJ, isRandom: isRandom))
                    }
                }
                if let feature = required[i], requiredStages[i] == stage {
                    add(feature.index, mask: FeatureMap.globalBit, autoZWNJ: true, autoZWJ: true, isRandom: false)
                }
                for feature in map.features where feature.stages[i] == stage {
                    guard let index = feature.indices[i] else { continue }
                    add(index, mask: feature.mask, autoZWNJ: feature.autoZWNJ, autoZWJ: feature.autoZWJ, isRandom: feature.isRandom)
                }
                return FeatureMapBuilder.sortedAndMerged(lookups)
            }
        }
        return map
    }

    /// 同一个特性被点了几次：后来的全局设置覆盖前面的，只作用一段的则和前面的默认值并存
    private func merged() -> [Request] {
        var result: [Request] = []
        for request in requests.sorted(by: { ($0.tag, $0.sequence) < ($1.tag, $1.sequence) }) {
            guard var kept = result.last, kept.tag == request.tag else {
                result.append(request)
                continue
            }
            if request.flags.contains(.global) {
                kept.flags.insert(.global)
                kept.maximum = request.maximum
                kept.standard = request.standard
            } else {
                kept.flags.remove(.global)
                kept.maximum = max(kept.maximum, request.maximum)
            }
            if request.flags.contains(.hasFallback) { kept.flags.insert(.hasFallback) }
            kept.stages = zip(kept.stages, request.stages).map(min)
            result[result.count - 1] = kept
        }
        return result
    }

    /// 查找表按编号顺序跑，不按特性的先后
    private static func sortedAndMerged(_ lookups: [FeatureMap.Lookup]) -> [FeatureMap.Lookup] {
        var result: [FeatureMap.Lookup] = []
        for lookup in lookups.sorted(by: { $0.index < $1.index }) {
            if var last = result.last, last.index == lookup.index {
                last.mask |= lookup.mask
                last.autoZWNJ = last.autoZWNJ && lookup.autoZWNJ
                last.autoZWJ = last.autoZWJ && lookup.autoZWJ
                result[result.count - 1] = last
            } else {
                result.append(lookup)
            }
        }
        return result
    }
}
