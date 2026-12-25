import AppKit
import Combine

/// App-wide setup: the appearance setting, and clearing history on quit when asked.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Set up early so a click on a website's notification reaches Capri even at launch.
        _ = WebNotifications.shared

        BrowsingData.clearAppNetworkData()

        SettingsStore.shared.$values
            .map(\.appearance)
            .removeDuplicates()
            .sink { appearance in
                MainActor.assumeIsolated {
                    switch appearance {
                    case .system: NSApp.appearance = nil
                    case .light: NSApp.appearance = NSAppearance(named: .aqua)
                    case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
                    }
                }
            }
            .store(in: &cancellables)
    }

    /// Links from other apps, when Capri is the default browser.
    func application(_ application: NSApplication, open urls: [URL]) {
        LinkRouter.shared.open(urls)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let running = DownloadManager.shared.runningCount
        guard running > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = running == 1 ? "A download is still running." : "\(running) downloads are still running."
        alert.informativeText = "If you quit now, unfinished downloads are cancelled."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Don't Quit")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        SessionStore.shared.saveNow()
        PendingSaves.flushAll()
        if SettingsStore.shared.values.clearHistoryOnQuit {
            BrowsingData.clearHistory(since: nil)
        }
    }
}
