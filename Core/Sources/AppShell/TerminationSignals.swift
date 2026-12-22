import Darwin
import Dispatch

/// 让 SIGTERM / SIGINT / SIGHUP 走正常的退出流程（先结束各窗口的 shell）。同一个信号来第二次就直接终止。
final class TerminationSignals {
    private let sources: [DispatchSourceSignal]

    init(onSignal: @escaping () -> Void) {
        sources = [SIGTERM, SIGINT, SIGHUP].map { number in
            // 装一个真的处理函数，不能用 SIG_IGN：忽略状态会被 shell 继承，里面的程序就收不到 Ctrl+C 了
            signal(number) { signal($0, SIG_DFL) }
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler(handler: onSignal)
            source.resume()
            return source
        }
    }
}
