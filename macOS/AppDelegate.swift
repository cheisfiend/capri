import AppKit
import Combine

/// App-wide setup: the appearance setting, and clearing history on quit when asked.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Set up early so a click on a website's notification reaches Capri even at launch.
        _ = WebNotifications.shared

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

    func applicationWillTerminate(_ notification: Notification) {
        PendingSaves.flushAll()
        if SettingsStore.shared.values.clearHistoryOnQuit {
            HistoryStore.shared.clear(since: nil)
            ClosedTabList.shared.removeAll()
        }
    }
}
