import RowLayout

/// 终端里选区的一个端点。往下拖过了头的话，它可以落到查找条上。
///
/// 行用身份记，不用下标：回滚区从头上丢行时端点不用跟着改。
enum DocumentPosition: Equatable {
    /// 所有行之前。端点所在的行被丢掉、整屏重建之后，端点也退到这里
    case start
    case row(id: Int, version: Int, RowPosition)
    /// 所有行之后
    case end
    /// 查找条里，输入框之前
    case findBar
    /// 查找条的计数里
    case counter(Int)
}

/// 端点换算成此刻的行下标，可以比先后。row 等于行数是"所有行之后"，再往后依次是查找框和计数。
struct Place: Comparable {
    var row: Int
    var position: RowPosition

    init(row: Int, _ position: RowPosition) {
        self.row = row
        self.position = position
    }

    static func < (a: Place, b: Place) -> Bool { a.row != b.row ? a.row < b.row : a.position < b.position }
}
