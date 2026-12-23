import AppShell
import Foundation
import TerminalUI

private let fonts = Bundle.main.resourceURL!.appendingPathComponent("Fonts")
private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

TerminalApplication.run { window, directory in
    TerminalPane(window: window, directory: directory, fontsDirectory: fonts, appVersion: version)
}
