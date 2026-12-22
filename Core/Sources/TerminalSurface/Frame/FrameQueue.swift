/// 要在下一帧里做的事，相当于原版的几个 requestAnimationFrame。
///
/// 同一件事排着队的时候不重复排：每次输出都会要求重画，不去重的话一帧里会积压成千上万个。
/// 一帧里新排进来的留到下一帧，和浏览器一样。
struct FrameQueue {
    enum Task { case resize, render, scrollToBottom }

    private var queued: [Task] = []
    private var waiting: Set<Task> = []

    var isEmpty: Bool { queued.isEmpty }

    mutating func schedule(_ task: Task) {
        if waiting.insert(task).inserted { queued.append(task) }
    }

    /// 取走到目前为止排进来的，按先后次序
    mutating func takeAll() -> [Task] {
        defer { queued.removeAll(keepingCapacity: true) }
        return queued
    }

    /// 开始执行某一件之前调用：从这时起它才可以再排一次。还没轮到的那些仍然算排着
    mutating func begin(_ task: Task) { waiting.remove(task) }
}
