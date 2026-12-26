import AppKit
import Combine

/// App-wide setup: the appearance setting, and clearing history on quit when asked.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var cancellables: Set<AnyCancellable> = []

    /// Looks for new block lists a while after launch, then a few times a day. It only goes online
    /// when the lists are a few days old and the setting allows it.
    private func keepBlockListsFresh() {
        Task {
            try? await Task.sleep(for: .seconds(30))
            while !Task.isCancelled {
                await ContentBlockers.shared.updateIfDue(settings: SettingsStore.shared.values)
                try? await Task.sleep(for: .seconds(6 * 3_600))
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Set up early so a click on a website's notification reaches Capri even at launch.
        WebNotifications.shared.onOpenPage = { LinkRouter.shared.open([$0]) }

        BrowsingData.clearAppNetworkData()
        PageSource.removeLeftovers()
        keepBlockListsFresh()
        CloudSync.shared.start()
        // Tells iCloud where to send word of changes from other devices.
        if CloudSync.shared.isAvailable { NSApp.registerForRemoteNotifications() }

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

    func applicationDidBecomeActive(_ notification: Notification) { CloudSync.shared.refresh() }

    /// Links from other apps, when Capri is the default browser.
    func application(_ application: NSApplication, open urls: [URL]) {
        LinkRouter.shared.open(urls)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let running = TabStore.runningDownloads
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
        CloudSync.shared.flush()
        PendingSaves.flushAll()
        if SettingsStore.shared.values.clearHistoryOnQuit {
            BrowsingData.clearHistory(since: nil)
        }
    }
}
