import Darwin

/// Finder 拉起的 app 默认只能开几百到几千个文件，shell 会继承这个限制。
/// 原版跑在 node 上，node 启动时会把软限制提到能提的最高，于是 `ulimit -n` 看到的是 1048575；照做。
enum FileDescriptorLimit {
    /// 限制是整个进程的，做一次就够
    static let raiseOnce: Void = {
        let infinity = rlim_t(Int64.max)                        // RLIM_INFINITY 是带强转的宏，Swift 里没有
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0, limit.rlim_cur != limit.rlim_max else { return }
        if limit.rlim_max != infinity {
            limit.rlim_cur = limit.rlim_max
            setrlimit(RLIMIT_NOFILE, &limit)
            return
        }
        // 硬限制写着"无限"，实际能到多少由内核参数决定，只能二分试
        var low = limit.rlim_cur
        var high: rlim_t = 1 << 20
        while low + 1 < high {
            limit.rlim_cur = low + (high - low) / 2
            if setrlimit(RLIMIT_NOFILE, &limit) == 0 { low = limit.rlim_cur } else { high = limit.rlim_cur }
        }
    }()
}
