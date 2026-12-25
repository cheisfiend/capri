import AppKit
import SwiftUI

/// Opens links other apps send to Capri: in the front normal window, or a new one.
///
/// Links never go to a private window, since the app that sent them isn't private.
@MainActor
final class LinkRouter {

    static let shared = LinkRouter()

    /// Links waiting for a window, which takes them when it appears.
    private var waiting: [URL] = []
    private let windows = NSHashTable<BrowserWindowState>.weakObjects()

    func register(_ window: BrowserWindowState) {
        windows.add(window)
        openWaiting(in: window)
    }

    func open(_ urls: [URL]) {
        // Only web links: nothing else should be able to come in this way.
        waiting += urls.filter { $0.scheme?.lowercased() == "http" || $0.scheme?.lowercased() == "https" }
        guard !waiting.isEmpty else { return }
        if let window = frontWindow {
            openWaiting(in: window)
            NSApp.activate()
            window.window?.makeKeyAndOrderFront(nil)
        } else {
            // SwiftUI opens no window by itself when a link launches the app. The link can arrive
            // before launching has finished, so wait a turn and check again.
            Task {
                if !waiting.isEmpty, frontWindow == nil { EnvironmentValues().openWindow(id: CapriApp.windowID) }
            }
        }
    }

    private var frontWindow: BrowserWindowState? {
        let open = windows.allObjects.filter { !$0.isPrivate && $0.window != nil && !$0.isClosed }
        return NSApp.orderedWindows.lazy.compactMap { window in open.first { $0.window === window } }.first
            // A minimized window isn't in the ordered list.
            ?? open.first
    }

    private func openWaiting(in window: BrowserWindowState) {
        let urls = waiting
        waiting = []
        urls.forEach(window.openFromMenu)
    }
}
