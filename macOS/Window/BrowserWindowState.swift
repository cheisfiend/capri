import AppKit
import Combine
import SwiftUI

/// Everything one Capri window owns: its tabs, its side panel and its `NSWindow`.
/// Menu commands reach the focused window through this object.
@MainActor
final class BrowserWindowState: ObservableObject {

    let tabs: TabStore
    let panel = SidePanelController()

    /// Fires when something (⌘L, a new blank tab) wants the address field focused.
    let focusAddressRequests = PassthroughSubject<Void, Never>()

    weak var window: NSWindow?

    /// Keeps the traffic lights inside the side panel.
    var trafficLights: TrafficLightPositioner?

    private var cancellables: Set<AnyCancellable> = []

    init(initialURL: URL? = nil) {
        tabs = TabStore(initialURL: initialURL)

        // Re-publish nested changes so views that observe the window state stay current.
        tabs.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
        panel.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    var selectedTab: BrowserTab? { tabs.selectedTab }

    // MARK: - Commands

    func newTab() {
        tabs.newTab()
        focusAddress()
    }

    func closeSelectedTab() {
        guard let tab = tabs.selectedTab else { return }
        if !tabs.close(tab) {
            window?.performClose(nil)
        }
    }

    func focusAddress() {
        panel.reveal()
        focusAddressRequests.send()
    }

    func reload() { selectedTab?.reload() }
    func goBack() { selectedTab?.goBack() }
    func goForward() { selectedTab?.goForward() }

    /// Gives keyboard focus back to the page, e.g. after leaving the address field.
    func focusWebView() {
        guard let webView = selectedTab?.webView else { return }
        webView.window?.makeFirstResponder(webView)
    }
}
