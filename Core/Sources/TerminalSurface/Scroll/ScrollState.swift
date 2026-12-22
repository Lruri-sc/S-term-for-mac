/// 终端容器滚到了哪里。单位设备像素，向下为正。
///
/// 滚轮给的位移可以带小数，零头要留着，不然慢慢划触控板时画面不动；画面和其余所有计算都用取整后的位置。
struct ScrollState {
    private var exact = 0.0
    private(set) var maximum = 0
    /// 上一帧结束时的位置。和它不一样才算"滚动过"
    private var committed = 0
    /// 欠着一次滚动事件，下一帧开头派发
    private(set) var owesEvent = false

    /// 画面实际用的位置
    var offset: Int { Int((exact + 0.5).rounded(.down)) }

    /// 有人滚动：滚轮、敲键后回到底部、查找跳到命中处……返回画面动没动
    @discardableResult mutating func scroll(to target: Double) -> Bool {
        let before = offset
        exact = max(0, min(Double(maximum), target))
        guard offset != before else { return false }
        if offset != committed { owesEvent = true }
        return true
    }

    /// 滚轮：在带零头的位置上接着加
    @discardableResult mutating func scroll(by delta: Double) -> Bool { scroll(to: exact + delta) }

    /// 重新排版之后内容或容器的高度变了
    mutating func setMaximum(_ value: Int) {
        maximum = max(0, value)
        exact = min(exact, Double(maximum))
    }

    /// 滚动锚定带来的修正：画面上看着没动，所以不算用户在滚
    mutating func compensate(by delta: Int) {
        exact = max(0, min(Double(maximum), exact + Double(delta)))
    }

    /// 画面外的内容补齐之后变高了，贴着底看的人什么也没看见：连滚动事件都不该有
    mutating func followBottom() {
        exact = Double(maximum)
        committed = maximum
    }

    /// 换了缩放比：还停在原来的地方
    mutating func rescale(by ratio: Double) {
        exact *= ratio
        committed = offset
    }

    mutating func takeEvent() -> Bool {
        defer { owesEvent = false }
        return owesEvent
    }

    /// 一帧结束。这期间因为排版改变的位置也要补一次滚动事件
    mutating func commit() {
        if offset != committed { owesEvent = true }
        committed = offset
    }
}
