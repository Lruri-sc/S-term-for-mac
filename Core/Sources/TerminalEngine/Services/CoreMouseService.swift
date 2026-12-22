/// 程序要了哪些鼠标事件
enum MouseProtocol: String {
    case NONE = "none"
    /// 只有按下
    case X10 = "x10"
    /// 按下、松开、滚轮
    case VT200 = "vt200"
    /// 再加按住拖动
    case DRAG = "drag"
    /// 所有移动
    case ANY = "any"
}

/// 鼠标事件的编码格式
enum MouseEncoding {
    case DEFAULT, SGR, SGR_PIXELS
}

/// 鼠标跟踪状态（CoreMouseService）。事件的编码和发送由界面层自己做，这里只记程序选了什么。
final class CoreMouseService {
    var activeProtocol = MouseProtocol.NONE
    var activeEncoding = MouseEncoding.DEFAULT

    func reset() {
        activeProtocol = .NONE
        activeEncoding = .DEFAULT
    }
}
