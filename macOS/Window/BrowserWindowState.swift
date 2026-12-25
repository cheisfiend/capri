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

    /// The window's real close, minimize and zoom buttons, shown with the panel.
    var trafficLights: NativeTrafficLights?

    /// Where those buttons sit, so the panel header can make room for them and line up.
    @Published var trafficLightsCenterY: CGFloat = 26
    @Published var trafficLightsTrailingX: CGFloat = 76

    private let externalLinks = ExternalLinkOpener()
    private var cancellables: Set<AnyCancellable> = []

    var isPrivate: Bool { tabs.isPrivate }

    init(initialURL: URL? = nil, isPrivate: Bool = false) {
        tabs = TabStore(initialURL: initialURL, isPrivate: isPrivate)

        // Re-publish nested changes so views that observe the window state stay current.
        tabs.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
        panel.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
        tabs.closedTabs.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)

        tabs.onOpenExternalURL = { [weak self] url, host, isUserAction in
            self?.externalLinks.open(url, from: host, isUserAction: isUserAction, in: self?.window)
        }

        tabs.onChooseFiles = { [weak self] parameters, answer in
            guard let window = self?.window else { return answer(nil) }
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.canChooseFiles = true
            panel.beginSheetModal(for: window) { response in
                MainActor.assumeIsolated { answer(response == .OK ? panel.urls : nil) }
            }
        }
        // Slide the panel in for a moment when a download starts, so it doesn't go unnoticed.
        tabs.downloads.$items
            .map { $0.first?.id }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.window?.isKeyWindow == true, self.tabs.downloads.runningCount > 0
                    else { return }
                    self.panel.peek()
                }
            }
            .store(in: &cancellables)
        tabs.onCloseLastTab = { [weak self] in self?.window?.close() }

        // Clicking a website's notification brings back the tab that sent it.
        NotificationCenter.default.publisher(for: WebNotifications.focusTabNotification)
            .sink { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let tab = note.object as? BrowserTab,
                          self.tabs.tabs.contains(where: { $0 === tab }) else { return }
                    self.tabs.select(tab)
                    NSApp.activate()
                    self.window?.makeKeyAndOrderFront(nil)
                }
            }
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
        close(tab)
    }

    /// Closes a tab, and the window with it when it was the only one.
    func close(_ tab: BrowserTab) {
        if !tabs.close(tab) { window?.close() }
    }

    /// Takes over a window, and ends its tabs when it closes.
    func attach(to window: NSWindow) {
        self.window = window
        // Compared here instead of passed as `object:`, which would keep the window alive.
        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
            .sink { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window, note.object as? NSWindow === window else { return }
                    self.tabs.closeAll()
                }
            }
            .store(in: &cancellables)
    }

    func focusAddress() {
        panel.reveal()
        focusAddressRequests.send()
    }

    /// Shows History or Bookmarks: switches to a tab already showing it, else uses the
    /// current tab if it is empty, else opens a new tab.
    func show(_ page: InternalPage) {
        if let existing = tabs.tabs.first(where: { $0.internalPage == page }) {
            tabs.select(existing)
        } else if let tab = selectedTab, tab.isBlank {
            tab.open(page)
        } else {
            tabs.newTab().open(page)
        }
    }

    /// The bookmark sheet on screen, if any.
    @Published var bookmarkDraft: BookmarkDraft?

    /// Adds the current page to bookmarks, or edits its bookmark if it has one.
    func bookmarkCurrentPage() {
        guard let tab = selectedTab, tab.internalPage == nil, let url = tab.url,
              url.scheme == "http" || url.scheme == "https" else { return }
        bookmarkDraft = .forPage(url: url, title: tab.title)
    }

    var canBookmarkCurrentPage: Bool {
        guard let tab = selectedTab, tab.internalPage == nil, let url = tab.url else { return false }
        return url.scheme == "http" || url.scheme == "https"
    }

    /// Opens a page picked from a menu in the current tab when it is empty, else in a new tab.
    func openFromMenu(_ url: URL) {
        if let tab = selectedTab, tab.isBlank {
            tab.load(url)
        } else {
            openInNewTab(url)
        }
    }

    /// Opens a page in a new tab next to the current one.
    func openInNewTab(_ url: URL, select: Bool = true) {
        tabs.newTab(url: url, select: select)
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
