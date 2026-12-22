/// 吃掉敲键之后余下的那串惯性滚轮。
///
/// 触控板有惯性：手指离开之后滚轮事件还会来一秒左右。敲键把视口拉回底部之后，剩下的事件要是照常
/// 处理，视口又被推上去一截；在 less 里按 q 退出，剩下的事件还会变成方向键落到 shell 上翻历史。
/// 事件之间一出现停顿，就是用户新的一次滚动，照常处理。
///
/// 时间由调用方给（毫秒，单调递增的时钟）。
public struct InertialWheelFilter {
    /// 惯性事件每帧一个（约 16ms），间隔到了这个值就不再算同一串
    public static let streamGapMilliseconds = 100.0

    private var lastWheelAt = -Double.infinity
    private var isAbsorbing = false

    public init() {}

    /// 每次发出键盘来的输入（按键、上屏的文字、粘贴）时调用
    public mutating func noteKeyboardInput(at milliseconds: Double) {
        if milliseconds - lastWheelAt < Self.streamGapMilliseconds { isAbsorbing = true }
    }

    /// 容器上每来一个滚轮事件，先于其它处理调用。返回 true 表示这个事件整个丢掉：不滚动，也不上报。
    public mutating func absorbsWheel(at milliseconds: Double) -> Bool {
        let continuesStream = milliseconds - lastWheelAt < Self.streamGapMilliseconds
        lastWheelAt = milliseconds
        if !continuesStream { isAbsorbing = false }
        return isAbsorbing
    }
}
