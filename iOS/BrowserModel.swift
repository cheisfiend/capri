import Combine
import SwiftUI
import WebKit

/// What the iPhone and iPad app shows: the normal tabs, the private ones, and what is on top.
@MainActor
final class BrowserModel: ObservableObject {

    enum Sheet: String, Identifiable {
        case address, tabs, bookmarks, history, settings
        var id: String { rawValue }
    }

    /// A link that belongs to another app, waiting for the user's yes.
    struct ExternalLink: Identifiable {
        let id = UUID()
        let url: URL
        /// The site that asked, or nil when the page has none.
        let host: String?
    }

    private let normalTabs: TabStore
    /// Made when the user goes private, and gone with everything in it when the last tab closes.
    @Published private var privateTabs: TabStore?
    /// Off while a link from another app shows in the normal tabs. The private ones stay open.
    @Published private var showsPrivate = false

    @Published var sheet: Sheet?
    /// The side panel, where the screen is wide enough for one.
    @Published var isPanelOpen = true
    @Published var externalLink: ExternalLink?
    @Published private(set) var notice: String?

    private var noticeTask: Task<Void, Never>?
    private var observers: Set<AnyCancellable> = []
    private var privateObserver: AnyCancellable?

    init() {
        normalTabs = TabStore(restoring: SessionStore.shared.takeNextWindow())
        connect(normalTabs)
        normalTabs.objectWillChange.sink { [weak self] in
            self?.objectWillChange.send()
            SessionStore.shared.setNeedsSave()
        }
        .store(in: &observers)
        normalTabs.onSessionChange = { SessionStore.shared.setNeedsSave() }
        SessionStore.shared.register(self) { [weak self] in
            self?.normalTabs.saveWorkspaces()
            return self?.normalTabs.savedWindow
        }
    }

    var isPrivate: Bool { showsPrivate && privateTabs != nil }
    var tabs: TabStore { isPrivate ? privateTabs ?? normalTabs : normalTabs }
    var selectedTab: BrowserTab? { tabs.selectedTab }

    private func connect(_ tabs: TabStore) {
        tabs.onOpenExternalURL = { [weak self] in self?.openExternally($0, from: $1) }
        tabs.onCloseLastTab = { [weak self, weak tabs] in
            if let tab = tabs?.selectedTab { self?.close(tab) }
        }
    }

    // MARK: - Tabs

    func newTab() {
        tabs.newTab()
        sheet = selectedTab?.isBlank == true ? .address : nil
    }

    func close(_ tab: BrowserTab) {
        // A page can close itself while the other tabs are on screen.
        let tabs = privateTabs.flatMap { $0.allTabs.contains { $0 === tab } ? $0 : nil } ?? normalTabs
        if tabs.close(tab) { return }
        if tabs === privateTabs { return leavePrivate() }
        // There is always a tab to come back to.
        tabs.newTab()
        tabs.close(tab)
    }

    func closeSelectedTab() {
        if let selectedTab { close(selectedTab) }
    }

    func select(_ tab: BrowserTab) {
        tabs.select(tab)
        sheet = nil
    }

    func enterPrivate() {
        showsPrivate = true
        guard privateTabs == nil else { return }
        let tabs = TabStore(isPrivate: true)
        connect(tabs)
        privateObserver = tabs.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        privateTabs = tabs
    }

    /// Closes the private tabs, and forgets their cookies and website data.
    func leavePrivate() {
        let tabs = privateTabs
        privateObserver = nil
        privateTabs = nil
        showsPrivate = false
        tabs?.closeAll()
    }

    /// Opens a link from another app. That app isn't private, so the link never joins private tabs.
    func openFromOtherApp(_ url: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        if isPrivate {
            showsPrivate = false
            show(notice: "Your Private Tabs Are Still Open")
        }
        open(url)
    }

    /// Opens a page in the current tab if it is empty, else in a new one.
    func open(_ url: URL) {
        if let selectedTab, selectedTab.isBlank { selectedTab.load(url) } else { tabs.newTab(url: url) }
        sheet = nil
    }

    // MARK: - Address

    /// Collects what the address field can suggest. Private tabs get nothing from the history.
    func gatherSuggestions(for suggester: AddressSuggester) {
        let open = tabs.allTabs.filter { $0.id != tabs.selectedTabID }.compactMap { tab in
            tab.url.map { SuggestionIndex.Tab(id: tab.id, title: tab.title, url: $0) }
        }
        suggester.begin(tabs: open, bookmarks: BookmarkStore.shared.allBookmarks, history: isPrivate ? [] : HistoryStore.shared.entries)
    }

    func open(_ suggestion: AddressSuggestion) {
        if case .tab(let id) = suggestion.source, let tab = tabs.allTabs.first(where: { $0.id == id }) {
            tabs.reveal(tab)
        } else {
            selectedTab?.load(suggestion.url)
        }
        sheet = nil
    }

    func open(typed text: String) {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        selectedTab?.load(userInput: text)
        sheet = nil
    }

    // MARK: - The page

    func toggleReader() {
        guard let tab = selectedTab, tab.isShowingWebPage else { return }
        Task { if await !tab.toggleReader() { show(notice: "No Article on This Page") } }
    }

    func findInPage() {
        guard let tab = selectedTab, tab.isShowingWebPage else { return }
        let webView = tab.visibleWebView
        webView.isFindInteractionEnabled = true
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    func toggleBookmark() {
        guard let tab = selectedTab, let url = tab.url else { return }
        if let bookmark = BookmarkStore.shared.bookmark(for: url) {
            BookmarkStore.shared.delete([bookmark.id])
            show(notice: "Bookmark Removed")
        } else {
            BookmarkStore.shared.addBookmark(title: tab.title, url: url)
            show(notice: "Bookmark Added")
        }
    }

    // MARK: - Other apps

    /// Email and phone links the user tapped open right away. Anything else is asked first, since
    /// a page could otherwise start other apps on its own.
    private func openExternally(_ url: URL, from source: ExternalLinkSource) {
        let trusted: Set<String> = ["mailto", "tel", "sms", "facetime", "facetime-audio"]
        switch source {
        case .page(let host, let isClick) where !(isClick && trusted.contains(url.scheme?.lowercased() ?? "")):
            if externalLink == nil { externalLink = ExternalLink(url: url, host: host.map(BrowserSettings.siteKey)) }
        case .user, .page:
            UIApplication.shared.open(url)
        }
    }

    // MARK: - Notices

    func show(notice text: String) {
        withAnimation { notice = text }
        AccessibilityNotification.Announcement(text).post()
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { withAnimation { notice = nil } }
        }
    }
}
