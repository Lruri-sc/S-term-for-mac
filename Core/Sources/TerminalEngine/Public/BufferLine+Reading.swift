// 渲染层读一行用的接口（= IBufferLine / IBufferCell）

extension BufferLine {
    /// 这一格占几列：1、2，宽字符的后半格是 0
    public func width(_ x: Int) -> Int {
        Int(getWidth(x))
    }

    /// 码点，空格子是 0。组合字符给最后一个 UTF-16 单元（= getCode()）
    public func codepoint(_ x: Int) -> UInt32 {
        let content = getContent(x)
        if content & Content.IS_COMBINED_MASK != 0 {
            return UInt32(getCombined(x).last ?? 0)
        }
        return content & Content.CODEPOINT_MASK
    }

    /// 这一格是不是由多个码点组成
    public func isCombined(_ x: Int) -> Bool {
        getContent(x) & Content.IS_COMBINED_MASK != 0
    }

    /// 整格的文本，空格子是空串（= getChars()）
    public func string(_ x: Int) -> String {
        var units: [UInt16] = []
        appendUTF16(x, to: &units)
        return String(decoding: units, as: UTF16.self)
    }

    /// 把整格的文本接到 text 后面，空格子什么都不加
    public func appendUTF16(_ x: Int, to text: inout [UInt16]) {
        let content = getContent(x)
        if content & Content.IS_COMBINED_MASK != 0 {
            text.append(contentsOf: getCombined(x))
        } else if content & Content.CODEPOINT_MASK != 0 {
            text.append(codePoint: content & Content.CODEPOINT_MASK)
        }
    }

    /// 这一格的样式
    public func attributes(_ x: Int) -> CellAttributes {
        CellAttributes(fg: getFg(x), bg: getBg(x), extended: getExtendedAttrs(x))
    }

    /// [startCol, endCol) 的文本，空格子当空格；trimRight 去掉行尾没写过的格子（写进去的空格保留）
    public func translateToString(trimRight: Bool, startCol: Int = 0, endCol: Int? = nil) -> [UInt16] {
        var endCol = endCol ?? length
        if trimRight {
            endCol = min(endCol, getTrimmedLength())
        }
        var result: [UInt16] = []
        result.reserveCapacity(max(endCol - startCol, 0))
        var x = startCol
        while x < endCol {
            let content = getContent(x)
            if content & Content.HAS_CONTENT_MASK == 0 {
                result.append(UInt16(WHITESPACE_CELL_CODE))
            } else {
                appendUTF16(x, to: &result)
            }
            // 宽字符的后半格跳过；单独落在后半格上时也得往前走
            x += max(Int(content >> Content.WIDTH_SHIFT), 1)
        }
        return result
    }

    /// 整格文本的码点
    func getCodePoints(_ x: Int) -> [UInt32] {
        var units: [UInt16] = []
        appendUTF16(x, to: &units)
        var codePoints: [UInt32] = []
        var i = 0
        while i < units.count {
            let unit = UInt32(units[i])
            i += 1
            if unit & 0xFC00 == 0xD800 && i < units.count && units[i] & 0xFC00 == 0xDC00 {
                codePoints.append((unit - 0xD800) << 10 + UInt32(units[i]) - 0xDC00 + 0x10000)
                i += 1
            } else {
                codePoints.append(unit)
            }
        }
        return codePoints
    }
}
