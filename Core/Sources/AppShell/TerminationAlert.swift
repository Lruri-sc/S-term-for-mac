import AppKit

/// 关窗、退出会把正在跑的程序一起结束，动手之前问一声。问法照系统的"终端"。
@MainActor
enum TerminationAlert {
    static func closingWindow(_ programs: [String]) -> NSAlert {
        make("Do you want to terminate running processes in this window?", "Closing this window", programs)
    }

    static func quitting(_ programs: [String]) -> NSAlert {
        make("Do you want to terminate running processes and quit?", "Quitting", programs)
    }

    private static func make(_ question: String, _ action: String, _ programs: [String]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = "\(action) will terminate the running \(programs.count == 1 ? "process" : "processes:") \(programs.joined(separator: ", "))."
        alert.addButton(withTitle: "Terminate")
        alert.addButton(withTitle: "Cancel")
        return alert
    }
}
