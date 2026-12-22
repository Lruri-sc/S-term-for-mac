/// 键盘焦点在哪
enum KeyboardFocus {
    /// 看不见的那个输入框里：敲的字、输入法都归终端
    case terminal
    case findField
    /// 哪个输入框都不在：用鼠标选了终端里的文字，或者点了窗口边距。按键仍然归终端，下一次敲键时焦点就回去了
    case page
}

/// 选区。整个窗口只有一个
enum PageSelection: Equatable {
    case none
    /// 插入点在终端的隐藏输入框里
    case terminalInput
    /// 在查找框里，具体选了什么看 `TextFieldModel.selection`
    case findField
    case document(DocumentRange)
}

struct DocumentRange: Equatable {
    /// 先落下的一端
    var base: DocumentPosition
    var extent: DocumentPosition
    /// 只有一个插入点、又停在折行的地方时：在上一行末尾，而不是下一行开头
    var isLineEnd = false
    /// 用鼠标、全选选出来的没有方向；用键盘扩过一次之后才有
    var isDirectional = false
}
