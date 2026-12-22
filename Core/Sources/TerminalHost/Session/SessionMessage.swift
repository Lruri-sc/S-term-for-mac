import Foundation

/// 不是 shell 打的、由终端自己插进输出里的文字
enum SessionMessage {
    /// 模拟真实终端的登录行（系统里由 login(1) 打印，我们直接拉起 shell 就没有）。终端名是随机编的。
    static func lastLogin(at date: Date = Date(), timeZone: TimeZone = .current,
                          terminalNumber: Int = .random(in: 100...999)) -> String {
        // JS 的 toDateString / toTimeString 永远是英文、公历，不随系统语言和历法变
        let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let now = calendar.dateComponents([.year, .month, .day, .weekday, .hour, .minute, .second], from: date)
        let day = "\(weekdays[now.weekday! - 1]) \(months[now.month! - 1]) \(padded(now.day!, 2)) \(padded(now.year!, 4))"
        let time = "\(padded(now.hour!, 2)):\(padded(now.minute!, 2)):\(padded(now.second!, 2))"
        return "Last login: \(day) \(time) on ttys\(terminalNumber)\r\n"
    }

    static func exited(code: Int32) -> String {
        "\r\n[Process exited with code \(code). Press Cmd/Ctrl+N for a new window.]\r\n"
    }

    private static func padded(_ number: Int, _ width: Int) -> String {
        let digits = String(number)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }
}
