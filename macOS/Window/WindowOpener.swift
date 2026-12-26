import SwiftUI

/// Opens Capri's windows from places that aren't views, such as links other apps send.
///
/// SwiftUI only hands out these actions to views and commands. `CapriCommands` passes them on as
/// soon as the menu bar is made, which happens at launch whether or not a window opens.
@MainActor
final class WindowOpener {

    static let shared = WindowOpener()

    private var actions: (openWindow: (String) -> Void, openSettings: () -> Void)?
    /// What was asked for before the actions arrived.
    private var waiting: [() -> Void] = []

    func use(openWindow: @escaping (String) -> Void, openSettings: @escaping () -> Void) {
        actions = (openWindow, openSettings)
        guard !waiting.isEmpty else { return }
        let requests = waiting
        waiting = []
        // Not while SwiftUI is still putting the menus together.
        Task { requests.forEach { $0() } }
    }

    func openWindow() { perform { $0.openWindow(CapriApp.windowID) } }

    func openPrivateWindow(for url: URL? = nil) {
        perform {
            BrowserWindowState.nextPrivateURL = url
            $0.openWindow(CapriApp.privateWindowID)
        }
    }

    func openSettings() { perform { $0.openSettings() } }

    private func perform(_ request: @escaping ((openWindow: (String) -> Void, openSettings: () -> Void)) -> Void) {
        if let actions {
            request(actions)
        } else {
            waiting.append { [weak self] in if let actions = self?.actions { request(actions) } }
        }
    }
}
