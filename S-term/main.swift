import AppShell
import Foundation
import TerminalUI

private let fonts = Bundle.main.resourceURL!.appendingPathComponent("Fonts")
private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

TerminalApplication.run { window in
    TerminalPane(window: window, fontsDirectory: fonts, appVersion: version)
}
