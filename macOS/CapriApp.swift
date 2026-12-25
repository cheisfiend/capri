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

        BrowserTab.makeWebView = { PageWebView(frame: .zero, configuration: $0) }
        PageWebView.openPrivately = { url in
            BrowserWindowState.nextPrivateURL = url
            EnvironmentValues().openWindow(id: Self.privateWindowID)
        }
    }

    static let windowID = "main"
    static let privateWindowID = "private"

    var body: some Scene {
        WindowGroup(id: Self.windowID) {
            BrowserView()
        }
        // LinkRouter opens links from other apps; without this each would also get its own window.
        .handlesExternalEvents(matching: [])
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CapriCommands()
        }

        // Private windows: no history, and a website data store that is never written to disk.
        WindowGroup("Private Window", id: Self.privateWindowID) {
            BrowserView(isPrivate: true)
        }
        .handlesExternalEvents(matching: [])
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)

        Settings {
            SettingsView()
        }
    }
}
