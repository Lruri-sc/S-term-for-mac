// SGR（CSI Pm m）

extension InputHandler {
    func charAttributes(_ params: Params) {
        // 单独一个 0 最常见，先走捷径
        if params.length == 1 && params[0] == 0 {
            InputHandler.processSGR0(&curAttrData)
            return
        }

        var attr = curAttrData
        var i = 0
        while i < params.length {
            let p = params[i]
            switch p {
            case 0:
                InputHandler.processSGR0(&attr)
            case 1:
                attr.fg |= FgFlags.BOLD
            case 2:
                attr.bg |= BgFlags.DIM
            case 3:
                attr.bg |= BgFlags.ITALIC
            case 4:
                let subParams = params.getSubParams(i)
                InputHandler.processUnderline(subParams.isEmpty ? 1 : Int(subParams[0]), &attr)
            case 5:
                attr.fg |= FgFlags.BLINK
            case 7:
                attr.fg |= FgFlags.INVERSE
            case 8:
                attr.fg |= FgFlags.INVISIBLE
            case 9:
                attr.fg |= FgFlags.STRIKETHROUGH
            case 21:
                InputHandler.processUnderline(Int(UnderlineStyle.DOUBLE), &attr)
            case 22:
                attr.fg &= ~FgFlags.BOLD
                attr.bg &= ~BgFlags.DIM
            case 23:
                attr.bg &= ~BgFlags.ITALIC
            case 24:
                InputHandler.processUnderline(Int(UnderlineStyle.NONE), &attr)
            case 25:
                attr.fg &= ~FgFlags.BLINK
            case 27:
                attr.fg &= ~FgFlags.INVERSE
            case 28:
                attr.fg &= ~FgFlags.INVISIBLE
            case 29:
                attr.fg &= ~FgFlags.STRIKETHROUGH
            case 30...37:
                InputHandler.setPaletteColor16(&attr.fg, p - 30)
            case 40...47:
                InputHandler.setPaletteColor16(&attr.bg, p - 40)
            case 90...97:
                InputHandler.setPaletteColor16(&attr.fg, p - 90 | 8)
            case 100...107:
                InputHandler.setPaletteColor16(&attr.bg, p - 100 | 8)
            case 38, 48, 58:
                i += InputHandler.extractColor(params, i, &attr)
            case 39:
                attr.fg &= ~(Attributes.CM_MASK | Attributes.RGB_MASK)
            case 49:
                attr.bg &= ~(Attributes.CM_MASK | Attributes.RGB_MASK)
            case 53:
                attr.bg |= BgFlags.OVERLINE
            case 55:
                attr.bg &= ~BgFlags.OVERLINE
            case 59:
                // 原版写入 -1，即颜色位全 1（RGB 白）；只有另外设了下划线样式时才存进格子
                attr.extended.underlineColor = .max
                attr.updateExtended()
            default:
                break
            }
            i += 1
        }
        curAttrData = attr
    }

    /// 16 色只改低 8 位，之前 RGB 色留下的高位不清 —— 原版如此
    private static func setPaletteColor16(_ color: inout UInt32, _ index: Int) {
        color &= ~(Attributes.CM_MASK | Attributes.PCOLOR_MASK)
        color |= Attributes.CM_P16 | UInt32(index)
    }

    /// 复位所有样式。链接不属于 SGR，保留
    private static func processSGR0(_ attr: inout AttributeData) {
        attr.fg = DEFAULT_ATTR_DATA.fg
        attr.bg = DEFAULT_ATTR_DATA.bg
        attr.extended.underlineStyle = UnderlineStyle.NONE
        attr.extended.underlineColor = 0
        attr.updateExtended()
    }

    private static func processUnderline(_ style: Int, _ attr: inout AttributeData) {
        // 没写（-1）和不认识的样式都当单线
        let style = style == -1 || style > 5 ? UnderlineStyle.SINGLE : UInt32(style)
        attr.extended.underlineStyle = style
        if style == UnderlineStyle.NONE {
            attr.fg &= ~FgFlags.UNDERLINE
        } else {
            attr.fg |= FgFlags.UNDERLINE
        }
        attr.updateExtended()
    }

    private static func updateAttrColor(_ color: UInt32, _ mode: Int32, _ c1: Int32, _ c2: Int32, _ c3: Int32) -> UInt32 {
        switch mode {
        case 2:
            return color & ~Attributes.RGB_MASK | Attributes.CM_RGB
                | AttributeData.fromColorRGB(Int(c1), Int(c2), Int(c3))
        case 5:
            return color & ~(Attributes.CM_MASK | Attributes.PCOLOR_MASK)
                | Attributes.CM_P256 | UInt32(bitPattern: c1) & 0xFF
        default:
            return color
        }
    }

    /// 解析 38 / 48 / 58 后面的颜色，分号写法、冒号写法和两者混用都认。返回多吃掉了几个参数
    private static func extractColor(_ params: Params, _ pos: Int, _ attr: inout AttributeData) -> Int {
        // 整理成 [目标, 颜色模式, 色彩空间, 值, 值, 值]。最多写到下标 6，SIMD8 装得下又不用分配内存
        var accu = SIMD8<Int32>(0, 0, -1, 0, 0, 0, 0, 0)
        /// 原版的数组写到下标 6 时会变长，后面的判断跟着它走
        var accuLength = 6
        /// 没写色彩空间的形式，值要往后错一格
        var cSpace = 0
        var advance = 0

        repeat {
            accu[advance + cSpace] = Int32(truncatingIfNeeded: params[pos + advance])
            let subParams = params.getSubParams(pos + advance)
            if !subParams.isEmpty {
                var i = 0
                repeat {
                    if accu[1] == 5 {
                        cSpace = 1
                    }
                    let index = advance + i + 1 + cSpace
                    accu[index] = subParams[i]
                    accuLength = max(accuLength, index + 1)
                    i += 1
                } while i < subParams.count && i + advance + 1 + cSpace < accuLength
                break
            }
            if (accu[1] == 5 && advance + cSpace >= 2) || (accu[1] == 2 && advance + cSpace >= 5) {
                break
            }
            if accu[1] != 0 {
                cSpace = 1
            }
            advance += 1
        } while advance + pos < params.length && advance + cSpace < accuLength

        // 没写的值当 0
        for i in 3...5 where accu[i] == -1 {
            accu[i] = 0
        }

        switch accu[0] {
        case 38:
            attr.fg = updateAttrColor(attr.fg, accu[1], accu[3], accu[4], accu[5])
        case 48:
            attr.bg = updateAttrColor(attr.bg, accu[1], accu[3], accu[4], accu[5])
        case 58:
            // 这里不更新 HAS_EXTENDED，原版如此：只设颜色不设样式时，颜色存不进格子
            attr.extended.underlineColor
                = updateAttrColor(attr.extended.underlineColor, accu[1], accu[3], accu[4], accu[5])
        default:
            break
        }
        return advance
    }
}
