import AppKit
import SwiftUI

@main
struct CapriApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // Capri has its own tabs in the side panel, so turn off AppKit's window tabs.
        NSWindow.allowsAutomaticWindowTabbing = false
        // Capri reopens its own windows (see SessionStore). Without this macOS would also bring
        // some back empty, private ones included.
        UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])
    }

    static let windowID = "main"

    var body: some Scene {
        WindowGroup(id: Self.windowID) {
            BrowserView()
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CapriCommands()
        }

        // Private windows: no history, and a website data store that is never written to disk.
        WindowGroup("Private Window", id: "private") {
            BrowserView(isPrivate: true)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)

        Settings {
            SettingsView()
        }
    }
}
