// OSC 序列：标题、颜色、超链接

/// 256 色之外的特殊颜色编号
enum SpecialColorIndex {
    static let FOREGROUND = 256
    static let BACKGROUND = 257
    static let CURSOR = 258
}

/// 程序对颜色提出的要求（OSC 4 / 10 / 11 / 12 / 104 / 110 / 111 / 112）
enum ColorRequest: Equatable {
    case report(index: Int)
    case set(index: Int, color: RGBColor)
    /// index 为 nil 表示恢复整个调色板
    case restore(index: Int?)
}

private let SEMICOLON: UInt16 = 0x3B
private let COLON: UInt16 = 0x3A

extension InputHandler {
    /// 内置处理的 OSC 编号
    static func handlesOsc(_ id: Int) -> Bool {
        switch id {
        case 0, 1, 2, 4, 8, 10, 11, 12, 104, 110, 111, 112: return true
        default: return false
        }
    }

    func dispatchOsc(_ id: Int, _ data: [UInt16]) {
        switch id {
        case 0, 2: onTitleChange?(String(decoding: data, as: UTF16.self))
        case 4: setOrReportIndexedColor(data)
        case 8: setHyperlink(data)
        case 10: setOrReportSpecialColor(data, SpecialColorIndex.FOREGROUND)
        case 11: setOrReportSpecialColor(data, SpecialColorIndex.BACKGROUND)
        case 12: setOrReportSpecialColor(data, SpecialColorIndex.CURSOR)
        case 104: restoreIndexedColor(data)
        case 110: onColor?([.restore(index: SpecialColorIndex.FOREGROUND)])
        case 111: onColor?([.restore(index: SpecialColorIndex.BACKGROUND)])
        case 112: onColor?([.restore(index: SpecialColorIndex.CURSOR)])
        // 1 是图标名，没有地方显示
        default: break
        }
    }

    // MARK: 颜色

    private func slots(_ data: [UInt16]) -> [String] {
        data.split(separator: SEMICOLON, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF16.self) }
    }

    /// 0 到 255 的十进制数，不接受正负号之类
    private func colorIndex(_ slot: String) -> Int? {
        guard !slot.isEmpty, slot.utf8.allSatisfy({ (0x30...0x39).contains($0) }), let index = Int(slot), index < 256
        else { return nil }
        return index
    }

    /// OSC 4 ; c ; spec ; c ; spec …
    private func setOrReportIndexedColor(_ data: [UInt16]) {
        var event: [ColorRequest] = []
        let slots = slots(data)
        for i in stride(from: 0, to: slots.count - 1, by: 2) {
            guard let index = colorIndex(slots[i]) else { continue }
            if slots[i + 1] == "?" {
                event.append(.report(index: index))
            } else if let color = parseColor(slots[i + 1]) {
                event.append(.set(index: index, color: color))
            }
        }
        if !event.isEmpty {
            onColor?(event)
        }
    }

    /// OSC 10 / 11 / 12 ; spec ; spec …，多出来的顺延给下一个编号
    private func setOrReportSpecialColor(_ data: [UInt16], _ firstIndex: Int) {
        for (slot, index) in zip(slots(data), firstIndex...SpecialColorIndex.CURSOR) {
            if slot == "?" {
                onColor?([.report(index: index)])
            } else if let color = parseColor(slot) {
                onColor?([.set(index: index, color: color)])
            }
        }
    }

    /// OSC 104 ; c ; c …，不带编号恢复全部
    private func restoreIndexedColor(_ data: [UInt16]) {
        if data.isEmpty {
            onColor?([.restore(index: nil)])
            return
        }
        let event = slots(data).compactMap(colorIndex).map { ColorRequest.restore(index: $0) }
        if !event.isEmpty {
            onColor?(event)
        }
    }

    // MARK: 超链接

    /// OSC 8 ; params ; uri。uri 里可以有没转义的分号
    private func setHyperlink(_ data: [UInt16]) {
        guard let separator = data.firstIndex(of: SEMICOLON) else { return }
        let params = trimmed(data[..<separator])
        let uri = data[(separator + 1)...]
        if !uri.isEmpty {
            createHyperlink(params, Array(uri))
        } else if params.isEmpty {
            finishHyperlink()
        }
    }

    private func createHyperlink(_ params: ArraySlice<UInt16>, _ uri: [UInt16]) {
        let idPrefix = Array("id=".utf16)
        let idParam = params.split(separator: COLON).first { $0.starts(with: idPrefix) }
        let id = idParam.map { Array($0.dropFirst(idPrefix.count)) }
        // 前一条链接没关就开新的，原版会先关掉它；只是换编号，直接覆盖效果一样
        curAttrData.extended.urlId = oscLinkService.registerLink(OscLinkData(id: id?.isEmpty == true ? nil : id, uri: uri))
        curAttrData.updateExtended()
    }

    private func finishHyperlink() {
        curAttrData.extended.urlId = 0
        curAttrData.updateExtended()
    }

    /// = String.prototype.trim()
    private func trimmed(_ text: ArraySlice<UInt16>) -> ArraySlice<UInt16> {
        guard let first = text.firstIndex(where: { !isJSWhitespace($0) }),
              let last = text.lastIndex(where: { !isJSWhitespace($0) }) else { return [] }
        return text[first...last]
    }

    private func isJSWhitespace(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: return true
        default: return false
        }
    }
}
