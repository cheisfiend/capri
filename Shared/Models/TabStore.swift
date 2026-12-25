import Combine
import Foundation
import WebKit

/// The ordered list of tabs in one browser window, and which one is selected.
///
/// Platform independent: the macOS window wraps it, and a future iOS app can too.
@MainActor
final class TabStore: ObservableObject {

    @Published private(set) var tabs: [BrowserTab] = []
    @Published private(set) var selectedTabID: BrowserTab.ID? {
        didSet { if selectedTabID != oldValue { selectedTab?.wake() } }
    }

    /// Recently closed tabs. Normal windows share one list, so a tab can be reopened after its
    /// window is gone; a private window keeps its own, which disappears with it.
    let closedTabs: ClosedTabList

    /// Files downloaded from this window's tabs, split the same way.
    let downloads: DownloadManager

    /// A private window keeps no history and shares no cookies or storage with other windows.
    let isPrivate: Bool

    /// Copied for every tab, so they use the same cookies, cache and process pool. Each tab gets a
    /// content controller of its own, since blocking can be off for the site in one of them.
    let configuration: WKWebViewConfiguration

    var selectedTab: BrowserTab? {
        tabs.first { $0.id == selectedTabID }
    }

    var selectedIndex: Int? {
        tabs.firstIndex { $0.id == selectedTabID }
    }

    private var settingsObserver: AnyCancellable?

    init(initialURL: URL? = nil, isPrivate: Bool = false, restoring saved: SavedWindow? = nil) {
        self.isPrivate = isPrivate
        closedTabs = isPrivate ? ClosedTabList() : .shared
        downloads = isPrivate ? DownloadManager() : .shared
        configuration = TabStore.makeConfiguration(isPrivate: isPrivate)
        applyShared(SettingsStore.shared.values)
        updateRuleLists(for: SettingsStore.shared.values)
        messageRouter.store = self
        clickedElementRouter.store = self
        if let saved, !saved.tabs.isEmpty {
            restore(saved)
            if initialURL != nil || saved.selectedIndex < 0 { newTab(url: initialURL) }
        } else {
            newTab(url: initialURL ?? SettingsStore.shared.values.newPageURL)
        }

        // Settings that live on each web view are applied to open tabs as they change.
        settingsObserver = SettingsStore.shared.$values
            .dropFirst()
            .sink { [weak self] values in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.applyShared(values)
                    self.updateRuleLists(for: values)
                    for tab in self.tabs {
                        self.installUserScripts(for: values, in: tab.webView.configuration.userContentController)
                        tab.apply(values)
                    }
                }
            }
        ruleListObserver = ContentBlockers.shared.$revision.dropFirst().sink { [weak self] _ in
            // The new value arrives before the change is made, so look once it has been.
            Task { @MainActor in self?.updateRuleLists(for: SettingsStore.shared.values) }
        }
    }

    private let messageRouter = TabMessageRouter()
    private let clickedElementRouter = ClickedElementRouter()
    private let privateZoom = PrivateZoom()

    /// A tab's own content controller, with Capri's scripts and message handlers.
    private func makeContentController() -> WKUserContentController {
        let controller = WKUserContentController()
        controller.addScriptMessageHandler(messageRouter, contentWorld: .page, name: WebNotifications.handlerName)
        controller.add(clickedElementRouter, contentWorld: ClickedElement.world, name: ClickedElement.handlerName)
        installUserScripts(for: SettingsStore.shared.values, in: controller)
        return controller
    }

    private func makeTab(url: URL? = nil) -> BrowserTab {
        let own = configuration.copy() as! WKWebViewConfiguration
        own.userContentController = makeContentController()
        return BrowserTab(configuration: own, url: url, isPrivate: isPrivate)
    }

    /// Page scripts are rebuilt when settings change, so the next page load sees them.
    private func installUserScripts(for settings: BrowserSettings, in controller: WKUserContentController) {
        controller.removeAllUserScripts()
        controller.addUserScript(WebNotifications.userScript(for: settings, isPrivate: isPrivate))
        controller.addUserScript(ClickedElement.script)
        if !WebFeatures.globalPrivacyControlHeader, settings.globalPrivacyControl {
            // Older WebKit can't send the Sec-GPC header; at least tell scripts.
            controller.addUserScript(WKUserScript(
                source: "Object.defineProperty(Navigator.prototype, 'globalPrivacyControl', { get: () => true, configurable: true });",
                injectionTime: .atDocumentStart, forMainFrameOnly: false
            ))
        }
    }

    /// Settings on the preferences, which every tab shares.
    private func applyShared(_ settings: BrowserSettings) {
        configuration.preferences.isFraudulentWebsiteWarningEnabled = settings.fraudulentWebsiteWarnings
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = !settings.blockPopups
    }

    /// Hands the tabs the tracker and ad lists the settings call for.
    private func updateRuleLists(for settings: BrowserSettings) {
        ruleListTask?.cancel()
        ruleListTask = Task { [weak self] in
            let lists = await ContentBlockers.shared.ruleLists(for: settings)
            guard !Task.isCancelled, let self else { return }
            self.ruleLists = lists
            self.tabs.forEach { $0.ruleLists = lists }
        }
    }

    /// Waits until the rule lists for the current settings are attached.
    private func rulesReady() async { await ruleListTask?.value }

    private var ruleLists: [WKContentRuleList] = []
    private var ruleListTask: Task<Void, Never>?
    private var ruleListObserver: AnyCancellable?

    func tab(for webView: WKWebView?) -> BrowserTab? {
        tabs.first { $0.webView === webView }
    }

    /// Opens links meant for other apps; the platform's interface decides how.
    var onOpenExternalURL: (@MainActor (_ url: URL, _ host: String?, _ isUserAction: Bool) -> Void)?

    #if os(macOS)
    /// Shows the file picker for a page's file input.
    var onChooseFiles: (@MainActor (WKOpenPanelParameters, @escaping @MainActor ([URL]?) -> Void) -> Void)?
    #endif

    /// Called when a page closes the only tab, so the window can close with it.
    var onCloseLastTab: (@MainActor () -> Void)?

    // MARK: - Tabs

    /// Opens a new tab after the selected one.
    @discardableResult
    func newTab(url: URL? = nil, select: Bool = true) -> BrowserTab {
        let start = url ?? (select ? SettingsStore.shared.values.newPageURL : nil)
        return insert(makeTab(url: start), select: select)
    }

    func select(_ tab: BrowserTab) {
        selectedTabID = tab.id
    }

    func select(index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectedTabID = tabs[index].id
    }

    func selectNext() {
        guard let index = selectedIndex, !tabs.isEmpty else { return }
        select(index: (index + 1) % tabs.count)
    }

    func selectPrevious() {
        guard let index = selectedIndex, !tabs.isEmpty else { return }
        select(index: (index - 1 + tabs.count) % tabs.count)
    }

    /// Closes a tab. Returns `false` when it was the last one, so the caller can close the window.
    @discardableResult
    func close(_ tab: BrowserTab) -> Bool {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return true }
        guard tabs.count > 1 else { return false }

        let wasSelected = tab.id == selectedTabID
        remember(tab)
        tab.close()
        tabs.remove(at: index)

        if wasSelected {
            select(index: min(index, tabs.count - 1))
        }
        return true
    }

    /// Ends every tab when the window closes, keeping them in the recently closed list.
    func closeAll() {
        tabs.reversed().forEach(remember)
        tabs.forEach { $0.close() }
        if isPrivate { downloads.cancelAll() }
        settingsObserver = nil
        ruleListObserver = nil
        ruleListTask?.cancel()
    }

    /// The tabs matching a search, best first, or every tab in order when it is empty.
    func search(_ query: String) -> [BrowserTab] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return tabs }
        // Capri's own pages have no web address, so they stand in under theirs.
        let searchable = tabs.compactMap { tab in
            (tab.internalPage.flatMap { URL(string: $0.address) } ?? tab.displayURL)
                .map { SuggestionIndex.Tab(id: tab.id, title: tab.displayTitle, url: $0) }
        }
        return SuggestionIndex(tabs: searchable, bookmarks: [], history: [], mergesTabs: false)
            .suggestions(for: query, limit: tabs.count)
            .compactMap { match in tabs.first { .tab($0.id) == match.source } }
    }

    // MARK: - Pinning and order

    /// Pinned tabs come first in `tabs`, always.
    var pinnedTabs: [BrowserTab] { tabs.filter(\.isPinned) }
    var unpinnedTabs: [BrowserTab] { tabs.filter { !$0.isPinned } }

    /// Pins a tab after the other pinned ones, or puts it back at the top of the others.
    func setPinned(_ pinned: Bool, _ tab: BrowserTab) {
        guard tab.isPinned != pinned, let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tab.isPinned = pinned
        tabs.remove(at: index)
        tabs.insert(tab, at: pinnedTabs.count)
    }

    /// Moves a tab to where another one is, pinning or unpinning it to match. Used while dragging.
    func move(_ tab: BrowserTab, to target: BrowserTab) {
        guard tab !== target, let from = tabs.firstIndex(where: { $0 === tab }),
              let to = tabs.firstIndex(where: { $0 === target }) else { return }
        let joinsGroup = tab.isPinned != target.isPinned
        tab.isPinned = target.isPinned
        tabs.remove(at: from)
        // Joining a group from above lands before the target; otherwise the tab takes its place.
        tabs.insert(tab, at: joinsGroup && from < to ? to - 1 : to)
    }

    /// Moves a tab to the end of the list, unpinning it.
    func moveToEnd(_ tab: BrowserTab) {
        guard let from = tabs.firstIndex(where: { $0 === tab }), from != tabs.count - 1 || tab.isPinned else { return }
        tab.isPinned = false
        tabs.append(tabs.remove(at: from))
    }

    /// The tab ⌘W goes to from a pinned one, which it leaves open: the nearest that isn't pinned.
    var tabAfterPinned: BrowserTab? { unpinnedTabs.first }

    // MARK: - Recently closed

    /// Adds a tab to the recently closed list. Also called for every tab when a window closes.
    func remember(_ tab: BrowserTab) {
        guard let url = tab.url else { return }
        closedTabs.add(ClosedTab(url: url, title: tab.title.isEmpty ? tab.displayTitle : tab.title))
    }

    /// Opens a recently closed tab again.
    func reopen(_ closed: ClosedTab) {
        closedTabs.remove(closed)
        if let tab = selectedTab, tab.isBlank {
            tab.load(closed.url)
        } else {
            newTab(url: closed.url)
        }
    }

    func reopenLastClosed() {
        guard let last = closedTabs.items.first else { return }
        reopen(last)
    }

    // MARK: - Session

    /// Called when something a saved session records may have changed.
    var onSessionChange: (@MainActor () -> Void)?

    /// The window's tabs for the next launch, or nil when none are worth reopening.
    var savedWindow: SavedWindow? {
        let saved = tabs.compactMap { tab in tab.savedTab.map { (id: tab.id, tab: $0) } }
        guard !saved.isEmpty else { return nil }
        return SavedWindow(tabs: saved.map(\.tab), selectedIndex: saved.firstIndex { $0.id == selectedTabID } ?? 0)
    }

    private func restore(_ saved: SavedWindow) {
        // Pinned tabs come first, whatever the file says.
        let savedTabs = saved.tabs.filter(\.isPinned) + saved.tabs.filter { !$0.isPinned }
        let restored = savedTabs.map { savedTab in
            let tab = makeTab()
            tab.restore(savedTab)
            connect(tab)
            return tab
        }
        tabs = restored
        guard saved.selectedIndex >= 0 else { return }
        selectedTabID = restored[min(max(saved.selectedIndex, 0), restored.count - 1)].id
        // Property observers don't run during init.
        selectedTab?.wake()
    }

    // MARK: - Private

    @discardableResult
    private func insert(_ tab: BrowserTab, select: Bool) -> BrowserTab {
        connect(tab)
        tabs.insert(tab, at: insertionIndex(select: select))
        if !select, let selectedTabID { lastBackgroundTab = (opener: selectedTabID, tab: tab.id) }
        if select || selectedTabID == nil {
            selectedTabID = tab.id
        }
        return tab
    }

    /// Routes what a tab asks for to the window.
    private func connect(_ tab: BrowserTab) {
        tab.onSessionChange = { [weak self] in self?.onSessionChange?() }
        tab.onRequestNewTab = { [weak self] configuration, _ in
            guard let self else { return nil }
            // WebKit's configuration comes with the opener's controller.
            configuration.userContentController = self.makeContentController()
            let child = BrowserTab(configuration: configuration, isPrivate: self.isPrivate)
            child.isOpenedByPage = true
            self.insert(child, select: true)
            return child.webView
        }
        tab.whenReady = { [weak self] in await self?.rulesReady() }
        tab.ruleLists = ruleLists
        tab.store = self
        tab.downloads = downloads
        if isPrivate {
            tab.privateZoom = privateZoom
            tab.onPrivateZoomChange = { [weak self] in
                self?.tabs.forEach { $0.applyZoom(SettingsStore.shared.values) }
            }
        }
        #if os(macOS)
        tab.onChooseFiles = { [weak self] parameters, answer in
            guard let choose = self?.onChooseFiles else { return answer(nil) }
            choose(parameters, answer)
        }
        #endif
        tab.onOpenExternalURL = { [weak self] in self?.onOpenExternalURL?($0, $1, $2) }
        tab.onRequestClose = { [weak self, weak tab] in
            guard let self, let tab else { return }
            if !self.close(tab) { self.onCloseLastTab?() }
        }
    }

    /// New tabs go after the selected one. Tabs opened in the background line up behind each
    /// other, so they keep the order they were opened in.
    private func insertionIndex(select: Bool) -> Int {
        if !select, let last = lastBackgroundTab, last.opener == selectedTabID,
           let index = tabs.firstIndex(where: { $0.id == last.tab }) {
            return index + 1
        }
        return max(selectedIndex.map { $0 + 1 } ?? tabs.endIndex, pinnedTabs.count)
    }

    private var lastBackgroundTab: (opener: BrowserTab.ID, tab: BrowserTab.ID)?

    private static func makeConfiguration(isPrivate: Bool) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = isPrivate ? .nonPersistent() : .default()
        configuration.preferences.isElementFullscreenEnabled = true
        // Present as Safari so sites serve their full desktop experience.
        configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        return configuration
    }
}

/// Passes messages from page scripts to the tab they came from. Holds the store weakly,
/// since the web view configuration keeps the router alive.
@MainActor
final class TabMessageRouter: NSObject, WKScriptMessageHandlerWithReply {
    weak var store: TabStore?

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) async -> (Any?, String?) {
        guard let tab = store?.tab(for: message.webView) else { return (nil, "No tab") }
        return await tab.handleNotificationMessage(message)
    }
}

/// A tab that was closed, kept so it can be reopened.
struct ClosedTab: Identifiable, Hashable, Sendable {
    let id = UUID()
    let url: URL
    let title: String
    var closedAt: Date = .now
}

/// Recently closed tabs, most recent first.
@MainActor
final class ClosedTabList: ObservableObject {
    static let shared = ClosedTabList()

    @Published private(set) var items: [ClosedTab] = []

    func add(_ tab: ClosedTab) {
        items.removeAll { $0.url == tab.url }
        items.insert(tab, at: 0)
        if items.count > 20 { items.removeLast() }
    }

    func remove(_ tab: ClosedTab) {
        items.removeAll { $0.id == tab.id }
    }

    /// Removes tabs closed since the given date, or all of them when it is nil.
    func removeAll(since date: Date? = nil) {
        items.removeAll { date == nil || $0.closedAt >= date! }
    }
}
