import CoreGraphics
import InputLogic

/// 画面与外界的接口：窗口视图实现它；离屏测试用一个只做记录的实现。全部在主线程调用。
public protocol TerminalSurfaceHost: AnyObject {
    /// 发给 PTY。fromUser：是不是用户自己敲 / 粘贴的（引擎自动应答、鼠标上报不算）
    func surface(_ surface: TerminalSurface, send text: [UInt16], fromUser: Bool)
    /// 老式鼠标上报（UTF-16，每个码元不超过 0xFF）：坐标是单字节，不能走 UTF-8
    func surface(_ surface: TerminalSurface, sendLegacyMouse report: [UInt16])
    func surface(_ surface: TerminalSurface, resizePTYTo cols: Int, rows: Int)
    /// 请求一帧（requestAnimationFrame）：下一个显示周期调用 `runFrame(at:)`
    func surfaceNeedsFrame(_ surface: TerminalSurface)
    /// 程序给窗口起了名字，原样送出来；空的是不要名字了
    func surface(_ surface: TerminalSurface, setTitle title: String)
    func surface(_ surface: TerminalSurface, openLink url: String)
    /// 输出里提到的可能是这几个文件，返回第一个真的有的。按着 Cmd 移动指针时一直在问，要很快答复
    func surface(_ surface: TerminalSurface, existingFileAmong candidates: [FileReference]) -> Int?
    func surface(_ surface: TerminalSurface, openFile file: FileReference)
    func surface(_ surface: TerminalSurface, setPointer pointer: TerminalSurface.Pointer)
    func surfaceRingBell(_ surface: TerminalSurface)
    /// 程序做完了，或者等着用户回话
    func surfaceNeedsAttention(_ surface: TerminalSurface)
    func surfaceReadClipboard(_ surface: TerminalSurface) -> String?
    func surface(_ surface: TerminalSurface, writeClipboard text: String)
    /// `textInput` 变了：插入点挪了位置，或者键盘换到 / 离开了查找框，输入法候选框要跟着走
    func surfaceTextInputChanged(_ surface: TerminalSurface)
    /// 组到一半的字已经就地上屏：系统输入法手里的那份要丢掉
    func surfaceFinishedComposition(_ surface: TerminalSurface)
    /// 用户点掉了 `notice`
    func surfaceNoticeDismissed(_ surface: TerminalSurface)
    /// 用户开始把选中的文字往外拖。image 是拖动时跟着指针的图，frame 是它此刻在内容区里的位置（CSS px）。
    /// 拖放结束后要回调 `dragOutEnded()`
    func surface(_ surface: TerminalSurface, dragOut text: String, image: CGImage, frame: CGRect)
}
