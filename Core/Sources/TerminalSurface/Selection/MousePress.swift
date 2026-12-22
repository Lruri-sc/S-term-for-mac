import CoreGraphics

/// 鼠标键按下之后、松开之前的状态
struct MousePress {
    /// 选区处在哪一步
    enum Progress {
        /// 按在已有的选区里面，还什么都没动：松开时才取消选区，拖动则是把文字拖出去
        case notStarted
        case caret
        case extended
    }

    /// 只有左键能拖
    let isLeft: Bool
    /// 按下的位置，对齐到设备像素。CSS px
    let point: CGPoint
    let time: Double
    let isInSelection: Bool
    /// 单击才可能拖出文字；开始选字之后就不再是了
    var mayDragText: Bool
    var progress = Progress.notStarted
    /// 正好按在查找框的插入点上
    var isOnCaret = false
    /// 这次拖动还没决定要不要自动滚动
    var mayAutoscroll = true

    /// 在选区里按住这么久再移动才是拖文字
    static let textDragDelay = 0.15
    /// 设备像素
    static let textDragDistance = 3.0
}
