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
    private(set) var isClosed = false

    /// The window's real close, minimize and zoom buttons, shown with the panel.
    var trafficLights: NativeTrafficLights?

    /// Where those buttons sit, so the panel header can make room for them and line up.
    @Published var trafficLightsCenterY: CGFloat = 26
    @Published var trafficLightsTrailingX: CGFloat = 76

    /// Where the window was last time, applied once it exists.
    private var restoredFrame: String?
    private let externalLinks = ExternalLinkOpener()
    private var cancellables: Set<AnyCancellable> = []

    var isPrivate: Bool { tabs.isPrivate }

    /// A link waiting for the private window that is about to open for it.
    static var nextPrivateURL: URL?

    init(isPrivate: Bool = false) {
        var initialURL: URL?
        if isPrivate { swap(&initialURL, &Self.nextPrivateURL) }
        // Private windows never take part in sessions.
        let saved = isPrivate ? nil : SessionStore.shared.takeNextWindow()
        restoredFrame = saved?.frame
        tabs = TabStore(initialURL: initialURL, isPrivate: isPrivate, restoring: saved)
        if !isPrivate { joinSession() }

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
            // The list publishes just before it changes; look at it after.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.window?.isKeyWindow == true, self.tabs.downloads.runningCount > 0
                    else { return }
                    self.panel.peek()
                }
            }
            .store(in: &cancellables)
        tabs.onCloseLastTab = { [weak self] in self?.window?.close() }

        // Menu items such as Find and Reload depend on what the selected tab shows.
        tabs.$selectedTabID
            .map { [weak tabs] id -> AnyPublisher<Void, Never> in
                guard let tab = tabs?.tabs.first(where: { $0.id == id }) else { return Empty().eraseToAnyPublisher() }
                return Publishers.Merge6(
                    tab.$url.removeDuplicates().map { _ in }, tab.$committedURL.removeDuplicates().map { _ in },
                    tab.$internalPage.removeDuplicates().map { _ in }, tab.$loadError.removeDuplicates().map { _ in },
                    tab.$zoom.removeDuplicates().map { _ in }, tab.$isMuted.removeDuplicates().map { _ in }
                ).eraseToAnyPublisher()
            }
            .switchToLatest()
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)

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

    /// Includes this window in the session saved for the next launch.
    private func joinSession() {
        SessionStore.shared.register(self) { [weak self] in
            guard let self, var saved = self.tabs.savedWindow else { return nil }
            if let window = self.window, !window.styleMask.contains(.fullScreen) { saved.frame = window.frameDescriptor }
            return saved
        }
        tabs.onSessionChange = { SessionStore.shared.setNeedsSave() }
        tabs.objectWillChange
            .sink { MainActor.assumeIsolated { SessionStore.shared.setNeedsSave() } }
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
        guard tab.isPinned else { return close(tab) }
        // Pinned tabs are there to stay, so ⌘W leaves them open.
        if let other = tabs.tabAfterPinned { tabs.select(other) } else { window?.close() }
    }

    /// Closes a tab, and the window with it when it was the only one.
    func close(_ tab: BrowserTab) {
        if !tabs.close(tab) { window?.close() }
    }

    /// Takes over a window, and ends its tabs when it closes.
    func attach(to window: NSWindow) {
        self.window = window
        NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .sink { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window, note.object as? NSWindow === window else { return }
                    SessionStore.shared.moveToFront(self)
                }
            }
            .store(in: &cancellables)
        if let restoredFrame { window.setFrame(from: restoredFrame) }
        restoredFrame = nil
        // Compared here instead of passed as `object:`, which would keep the window alive.
        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)
            .sink { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let window = self.window, note.object as? NSWindow === window else { return }
                    if !self.isPrivate { SessionStore.shared.unregister(self) }
                    self.isClosed = true
                    self.tabs.closeAll()
                }
            }
            .store(in: &cancellables)
    }

    func focusAddress() {
        panel.reveal()
        focusAddressRequests.send()
    }

    // MARK: - Address field

    /// Collects the pages the address field can suggest. Private windows only offer bookmarks
    /// and their own tabs, so nothing from the history shows up on screen there.
    func gatherSuggestions(for suggester: AddressSuggester) {
        let open = tabs.tabs.filter { $0.id != tabs.selectedTabID }.compactMap { tab in
            tab.url.map { SuggestionIndex.Tab(id: tab.id, title: tab.title, url: $0) }
        }
        suggester.begin(tabs: open, bookmarks: BookmarkStore.shared.allBookmarks,
                        history: isPrivate ? [] : HistoryStore.shared.entries)
    }

    /// Opens what was chosen in the address field: a suggestion, or the text as typed.
    func open(_ suggestion: AddressSuggestion?, typed text: String) {
        guard let suggestion else {
            selectedTab?.load(userInput: text)
            return
        }
        if case .tab(let id) = suggestion.source, let tab = tabs.tabs.first(where: { $0.id == id }) {
            let previous = selectedTab
            tabs.select(tab)
            // An empty tab opened only to get here has done its job.
            if let previous, previous.isBlank { tabs.close(previous) }
        } else {
            selectedTab?.load(suggestion.url)
        }
    }

    // MARK: - Overlays

    @Published var isSearchingTabs = false

    /// A short confirmation at the top of the page, such as "Address Copied".
    @Published private(set) var notice: String?
    private var noticeTask: Task<Void, Never>?

    private func show(notice text: String) {
        notice = text
        if let window {
            NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
                .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { notice = nil }
        }
    }

    func copyCurrentURL() {
        guard let url = selectedTab?.displayURL else { return }
        NSPasteboard.general.copy(url)
        show(notice: "Address Copied")
    }

    // MARK: - Developer tools

    func toggleInspector() {
        guard isShowingWebPage, let tab = selectedTab else { return }
        // Asking for the inspector is reason enough to allow it.
        if !SettingsStore.shared.values.webInspectorEnabled { SettingsStore.shared.values.webInspectorEnabled = true }
        tab.webView.allowInspection(true)
        tab.webView.toggleInspector()
    }

    func viewSource() {
        guard isShowingWebPage, let tab = selectedTab else { return }
        let title = "Source of \(AddressResolver.displayString(for: tab.committedURL))"
        Task {
            do {
                SourceWindow.show(try await PageSource.load(from: tab.webView), title: title)
            } catch {
                show(notice: "Couldn't Get the Page Source")
            }
        }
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

    /// Finding and printing need a web page on screen.
    var isShowingWebPage: Bool { selectedTab?.isShowingWebPage == true }

    func findInPage() {
        if isShowingWebPage { selectedTab?.find.open() }
    }

    func findAgain(forward: Bool) {
        guard isShowingWebPage, let find = selectedTab?.find else { return }
        guard !find.query.isEmpty else { return find.open() }
        Task { forward ? await find.next() : await find.previous() }
    }

    func printPage() {
        guard isShowingWebPage, let window, let webView = selectedTab?.webView else { return }
        let operation = webView.printOperation(with: .shared)
        operation.jobTitle = selectedTab?.displayTitle
        // WebKit's print view starts with no size, and prints nothing until it has one.
        operation.view?.frame = webView.bounds
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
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
