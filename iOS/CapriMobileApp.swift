import SwiftUI
import WebKit

/// Capri for iPhone and iPad: a small touch shell around the same core as the Mac app.
@main
struct CapriMobileApp: App {
    @UIApplicationDelegateAdaptor(MobileAppDelegate.self) private var appDelegate
    @StateObject private var model = BrowserModel()
    @ObservedObject private var settings = SettingsStore.shared
    @Environment(\.scenePhase) private var phase

    init() {
        TestHost.prepare()
        BrowserTab.makeWebView = { configuration in
            let webView = WKWebView(frame: .zero, configuration: configuration)
            webView.isFindInteractionEnabled = true
            return webView
        }
    }

    var body: some Scene {
        WindowGroup {
            BrowserScreen(model: model)
                .preferredColorScheme(settings.values.appearance.colorScheme)
                .onOpenURL { model.openFromOtherApp($0) }
        }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active:
                CloudSync.shared.refresh()
                Task { await ContentBlockers.shared.updateIfDue(settings: SettingsStore.shared.values) }
            case .background:
                // iOS may end Capri at any time from here on.
                SessionStore.shared.saveNow()
                CloudSync.shared.flush()
                PendingSaves.flushAll()
            default: break
            }
        }
        .commands { MobileCommands(model: model) }
    }
}

private extension AppearanceSetting {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

final class MobileAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        CloudSync.shared.start()
        // Tells iCloud where to send word of changes from other devices.
        if CloudSync.shared.isAvailable { application.registerForRemoteNotifications() }
        return true
    }
}

/// Shortcuts for an iPad with a keyboard, the same as on the Mac.
private struct MobileCommands: Commands {
    @ObservedObject var model: BrowserModel

    var body: some Commands {
        CommandMenu("Tabs") {
            Button("New Tab") { model.newTab() }.keyboardShortcut("t")
            Button("Close Tab") { model.closeSelectedTab() }.keyboardShortcut("w")
            Button("Next Tab") { model.tabs.selectNext() }.keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { model.tabs.selectPrevious() }.keyboardShortcut("[", modifiers: [.command, .shift])
            Divider()
            Button("Open Location…") { model.sheet = .address }.keyboardShortcut("l")
            Button("Show or Hide Side Panel") { withAnimation(.snappy) { model.isPanelOpen.toggle() } }.keyboardShortcut("\\")
        }
        CommandMenu("Page") {
            Button("Reload") { model.selectedTab?.reload() }.keyboardShortcut("r")
            Button("Reload Without Cache") { model.selectedTab?.reloadWithoutCache() }.keyboardShortcut("r", modifiers: [.command, .option])
            Button("Stop Loading") { model.selectedTab?.stop() }.keyboardShortcut(".")
            Button("Reader Mode") { model.toggleReader() }.keyboardShortcut("r", modifiers: [.command, .shift])
            Button("Find in Page…") { model.findInPage() }.keyboardShortcut("f")
            Button("Back") { model.selectedTab?.goBack() }.keyboardShortcut("[")
            Button("Forward") { model.selectedTab?.goForward() }.keyboardShortcut("]")
            Divider()
            Button("Bookmarks") { model.sheet = .bookmarks }.keyboardShortcut("b", modifiers: [.command, .option])
            Button("History") { model.sheet = .history }.keyboardShortcut("y")
        }
    }
}
