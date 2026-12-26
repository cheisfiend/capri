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

        tabs.onOpenExternalURL = { [weak self] url, source in
            self?.externalLinks.open(url, from: source, in: self?.window)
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
        tabs.onBringForward = { [weak self] in
            NSApp.activate()
            self?.window?.makeKeyAndOrderFront(nil)
        }
        tabs.onCloseLastTab = { [weak self] in self?.closeWindow() }

        // Menu items such as Find and Reload depend on what the selected tab shows.
        tabs.$selectedTabID
            .map { [weak tabs] id -> AnyPublisher<Void, Never> in
                guard let tab = tabs?.tabs.first(where: { $0.id == id }) else { return Empty().eraseToAnyPublisher() }
                return Publishers.Merge7(
                    tab.$url.removeDuplicates().map { _ in }, tab.$committedURL.removeDuplicates().map { _ in },
                    tab.$internalPage.removeDuplicates().map { _ in }, tab.$loadError.removeDuplicates().map { _ in },
                    tab.$zoom.removeDuplicates().map { _ in }, tab.$isMuted.removeDuplicates().map { _ in },
                    tab.reader.objectWillChange
                )
                .merge(with: tab.$isLoading.removeDuplicates().map { _ in })
                .eraseToAnyPublisher()
            }
            .switchToLatest()
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)

        // Clicking a website's notification brings back the tab that sent it.
        NotificationCenter.default.publisher(for: WebNotifications.focusTabNotification)
            .sink { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self, let tab = note.object as? BrowserTab,
                          self.tabs.allTabs.contains(where: { $0 === tab }) else { return }
                    self.tabs.reveal(tab)
                    NSApp.activate()
                    self.window?.makeKeyAndOrderFront(nil)
                }
            }
            .store(in: &cancellables)
    }

    /// Includes this window in the session saved for the next launch.
    private func joinSession() {
        SessionStore.shared.register(self) { [weak self] in
            guard let self else { return nil }
            self.tabs.saveWorkspaces()
            guard var saved = self.tabs.savedWindow else { return nil }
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
        if let other = tabs.tabAfterPinned { tabs.select(other) } else { closeWindow() }
    }

    /// Closes a tab, and the window with it when it was the only one.
    func close(_ tab: BrowserTab) {
        if !tabs.close(tab) { closeWindow() }
    }

    /// Asks about running downloads that would end with a private window.
    private var closeGuard: WindowCloseGuard?

    func closeWindow() {
        if mayCloseWindow() { window?.close() }
    }

    /// Whether the window can close right away. If not, the user is asked, and it closes on a yes.
    func mayCloseWindow() -> Bool {
        let running = tabs.downloads.runningCount
        guard isPrivate, running > 0, let window else { return true }
        guard window.attachedSheet == nil else { return false }
        let alert = NSAlert()
        alert.messageText = running == 1 ? "A download is still running." : "\(running) downloads are still running."
        alert.informativeText = "If you close this private window now, unfinished downloads are cancelled."
        alert.addButton(withTitle: "Close Window")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak window] response in
            MainActor.assumeIsolated { if response == .alertFirstButtonReturn { window?.close() } }
        }
        return false
    }

    /// Takes over a window, and ends its tabs when it closes.
    func attach(to window: NSWindow) {
        self.window = window
        if isPrivate { closeGuard = WindowCloseGuard(window) { [weak self] in self?.mayCloseWindow() ?? true } }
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
                    SourceWindow.closeAll(from: self)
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
        let open = tabs.allTabs.filter { $0.id != tabs.selectedTabID }.compactMap { tab in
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
        if case .tab(let id) = suggestion.source, let tab = tabs.allTabs.first(where: { $0.id == id }) {
            let previous = selectedTab
            // An empty tab opened only to get here has done its job.
            let isDone = previous?.isBlank == true && tabs.tabs.contains { $0 === tab }
            tabs.reveal(tab)
            if isDone, let previous { tabs.close(previous) }
        } else {
            selectedTab?.load(suggestion.url)
        }
    }

    // MARK: - Overlays

    enum Overlay { case tabs, palette }

    /// The search field floating over the page, if any.
    @Published var overlay: Overlay?

    func togglePalette() { overlay = overlay == .palette ? nil : .palette }

    /// Goes to a page picked in the command palette: its open tab, else a tab for it.
    func openFromPalette(_ suggestion: AddressSuggestion) {
        if case .tab = suggestion.source { open(suggestion, typed: "") } else { openFromMenu(suggestion.url) }
    }

    func openFromPalette(typed text: String) {
        (selectedTab?.isBlank == true ? selectedTab : tabs.newTab())?.load(userInput: text)
    }

    /// A short confirmation at the top of the page, such as "Address Copied".
    @Published private(set) var notice: String?
    /// Takes back what the notice is about. It then stays longer, with an Undo button.
    private(set) var undoNotice: (() -> Void)?
    private var noticeTask: Task<Void, Never>?

    func show(notice text: String, undo: (() -> Void)? = nil) {
        undoNotice = undo
        notice = text
        if let window {
            NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
                .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ])
        }
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(undo == nil ? 1.4 : 8))
            if !Task.isCancelled { hideNotice() }
        }
    }

    func undoFromNotice() {
        let undo = undoNotice
        hideNotice()
        undo?()
    }

    private func hideNotice() {
        noticeTask?.cancel()
        undoNotice = nil
        notice = nil
    }

    func copyCurrentURL() {
        guard let url = selectedTab?.displayURL else { return }
        NSPasteboard.general.copy(url)
        show(notice: "Address Copied")
    }

    // MARK: - Workspaces

    /// The workspace sheet on screen, if any.
    @Published var workspaceDraft: WorkspaceDraft?

    func open(workspace id: Workspace.ID?) {
        tabs.open(workspace: id)
        if selectedTab?.isBlank == true { focusAddress() } else { focusWebView() }
    }

    /// Opens a workspace by its place in the switcher, where the window's own tabs come first.
    func openWorkspace(at index: Int) {
        let all = [nil] + WorkspaceStore.shared.workspaces.map { Optional($0.id) }
        if all.indices.contains(index) { open(workspace: all[index]) }
    }

    func openWorkspace(after offset: Int) {
        let all = [nil] + WorkspaceStore.shared.workspaces.map { Optional($0.id) }
        let current = all.firstIndex(of: tabs.workspaceID) ?? 0
        open(workspace: all[(current + offset + all.count) % all.count])
    }

    func save(_ draft: WorkspaceDraft) {
        if let id = draft.workspaceID {
            WorkspaceStore.shared.edit(id, name: draft.name, symbol: draft.symbol)
        } else {
            tabs.newWorkspace(name: draft.name, symbol: draft.symbol, movingTabs: draft.movesTabs)
            if selectedTab?.isBlank == true { focusAddress() }
        }
    }

    // MARK: - Split view

    /// How much of the width the first pane takes.
    @Published var splitFraction = 0.5

    func toggleSplit() {
        if tabs.split != nil {
            tabs.closeSplit()
        } else {
            splitFraction = 0.5
            tabs.openSplit()
            if selectedTab?.isBlank == true { focusAddress() }
        }
    }

    func selectOtherPane() {
        tabs.selectOtherPane()
        focusWebView()
    }

    // MARK: - Reader Mode

    func toggleReader() {
        guard isShowingWebPage, let tab = selectedTab else { return }
        Task {
            if await !tab.toggleReader() { show(notice: "No Article on This Page") }
        }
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
                SourceWindow.show(try await PageSource.load(from: tab.webView), title: title, from: self)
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
        guard isShowingWebPage, let window, let webView = selectedTab?.visibleWebView else { return }
        let operation = webView.printOperation(with: .shared)
        operation.jobTitle = selectedTab?.displayTitle
        // WebKit's print view starts with no size, and prints nothing until it has one.
        operation.view?.frame = webView.bounds
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    func reload() { selectedTab?.reload() }
    func reloadWithoutCache() { selectedTab?.reloadWithoutCache() }
    func stopLoading() { selectedTab?.stop() }
    func goBack() { selectedTab?.goBack() }
    func goForward() { selectedTab?.goForward() }

    /// Gives keyboard focus back to the page, e.g. after leaving the address field.
    func focusWebView() {
        guard let webView = selectedTab?.visibleWebView else { return }
        webView.window?.makeFirstResponder(webView)
    }

    /// Takes the keyboard from the page for something that covers it. Returns false when the
    /// keyboard is somewhere else, such as the address field, where it stays.
    func takeFocus(from tab: BrowserTab) -> Bool {
        guard let window, tab.id == tabs.selectedTabID else { return false }
        let responder = window.firstResponder
        guard responder == nil || responder === window
                || (responder as? NSView)?.isDescendant(of: tab.visibleWebView) == true else { return false }
        window.makeFirstResponder(nil)
        return true
    }
}
