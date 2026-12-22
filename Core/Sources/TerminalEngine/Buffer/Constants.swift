// 行数据的位布局（common/buffer/Constants.ts）。名字和数值都与原版一致，对照源码时能直接搜到。

/// `content` 的位掩码：wcwidth(2 位) | 组合标志(1 位) | 码点(21 位)
enum Content {
    static let CODEPOINT_MASK: UInt32 = 0x1F_FFFF
    static let IS_COMBINED_MASK: UInt32 = 0x20_0000
    static let HAS_CONTENT_MASK: UInt32 = 0x3F_FFFF
    static let WIDTH_MASK: UInt32 = 0xC0_0000
    static let WIDTH_SHIFT: UInt32 = 22
}

/// `fg` / `bg` 低 26 位：颜色模式(2 位) | 颜色(24 位)
enum Attributes {
    static let PCOLOR_MASK: UInt32 = 0xFF
    static let RED_SHIFT: UInt32 = 16
    static let GREEN_SHIFT: UInt32 = 8
    static let CM_MASK: UInt32 = 0x300_0000
    static let CM_DEFAULT: UInt32 = 0
    static let CM_P16: UInt32 = 0x100_0000
    static let CM_P256: UInt32 = 0x200_0000
    static let CM_RGB: UInt32 = 0x300_0000
    static let RGB_MASK: UInt32 = 0xFF_FFFF
}

/// `fg` 高 6 位
enum FgFlags {
    static let INVERSE: UInt32 = 0x400_0000
    static let BOLD: UInt32 = 0x800_0000
    static let UNDERLINE: UInt32 = 0x1000_0000
    static let BLINK: UInt32 = 0x2000_0000
    static let INVISIBLE: UInt32 = 0x4000_0000
    static let STRIKETHROUGH: UInt32 = 0x8000_0000
}

/// `bg` 高 6 位
enum BgFlags {
    static let ITALIC: UInt32 = 0x400_0000
    static let DIM: UInt32 = 0x800_0000
    static let HAS_EXTENDED: UInt32 = 0x1000_0000
    static let PROTECTED: UInt32 = 0x2000_0000
    static let OVERLINE: UInt32 = 0x4000_0000
}

/// 扩展属性里除下划线颜色（低 26 位）以外的部分
enum ExtFlags {
    static let UNDERLINE_STYLE: UInt32 = 0x1C00_0000
    static let UNDERLINE_STYLE_SHIFT: UInt32 = 26
}

/// 下划线样式（SGR 4:x）
enum UnderlineStyle {
    static let NONE: UInt32 = 0
    static let SINGLE: UInt32 = 1
    static let DOUBLE: UInt32 = 2
    static let CURLY: UInt32 = 3
    static let DOTTED: UInt32 = 4
    static let DASHED: UInt32 = 5
}

/// 空格子：没写过东西，和写进去的空格（码点 32）不是一回事
let NULL_CELL_CODE: UInt32 = 0
let NULL_CELL_WIDTH: UInt32 = 1
let WHITESPACE_CELL_CODE: UInt32 = 32
