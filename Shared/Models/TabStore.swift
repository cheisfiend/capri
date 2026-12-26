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
        didSet {
            guard selectedTabID != oldValue else { return }
            // Choosing a tab that isn't in the split shows it in the pane that had the focus.
            if var split, let selectedTabID, !split.contains(selectedTabID), let oldValue {
                split.replace(oldValue, with: selectedTabID)
                self.split = split
                // An empty pane has done its job once something else takes its place.
                if let old = tabs.first(where: { $0.id == oldValue }), old.isBlank { close(old) }
            }
            selectedTab?.wake()
        }
    }

    /// The two tabs shown side by side, if any. The selected tab is always one of them.
    @Published private(set) var split: SplitView?

    /// The workspace whose tabs these are, or nil for the window's own.
    @Published private(set) var workspaceID: Workspace.ID?
    /// The tabs of the window's other workspaces, still loaded.
    private var parked: [Workspace.ID?: ParkedTabs] = [:]

    /// Every tab of the window, in whichever workspace.
    var allTabs: [BrowserTab] { tabs + parked.values.flatMap(\.tabs) }

    /// Recently closed tabs. Normal windows share one list, so a tab can be reopened after its
    /// window is gone; a private window keeps its own, which disappears with it.
    var closedTabs: ClosedTabList { stores.closedTabs }

    /// Files downloaded from this window's tabs, split the same way.
    var downloads: DownloadManager { stores.downloads }

    private let stores: BrowserStores

    /// A private window keeps no history and shares no cookies or storage with other windows.
    let isPrivate: Bool

    /// Copied for every tab, so they use the same cookies, cache and process pool. Each tab gets a
    /// content controller of its own, since blocking can be off for the site in one of them.
    let configuration: WKWebViewConfiguration

    var selectedTab: BrowserTab? {
        tabs.first { $0.id == selectedTabID }
    }

    /// Whether a tab is selected, or shares the window with the selected one.
    func isOnScreen(_ tab: BrowserTab) -> Bool {
        tab.id == selectedTabID || (split?.contains(tab.id) == true && tabs.contains { $0 === tab })
    }

    var selectedIndex: Int? {
        tabs.firstIndex { $0.id == selectedTabID }
    }

    private var settingsObserver: AnyCancellable?

    /// The tabs of every window that is open, private ones included.
    static var openStores: [TabStore] { all.allObjects.filter { !$0.isClosed } }
    private static let all = NSHashTable<TabStore>.weakObjects()
    private var isClosed = false

    /// - Parameter stores: What the tabs share with other windows; the app's own by default.
    init(initialURL: URL? = nil, isPrivate: Bool = false, restoring saved: SavedWindow? = nil, stores: BrowserStores? = nil) {
        let stores = stores ?? .shared
        self.isPrivate = isPrivate
        self.stores = isPrivate ? stores.forPrivateWindow : stores
        scriptSettings = ScriptSettings(stores.settings.values)
        configuration = TabStore.makeConfiguration(isPrivate: isPrivate)
        applyShared(stores.settings.values)
        updateRuleLists(for: stores.settings.values)
        Self.all.add(self)
        messageRouter.store = self
        clickedElementRouter.store = self
        if let saved, !saved.tabs.isEmpty {
            restore(saved)
            if initialURL != nil || saved.selectedIndex < 0 { newTab(url: initialURL) }
        } else if saved?.workspace == nil || initialURL != nil {
            newTab(url: initialURL ?? stores.settings.values.newPageURL)
        }

        if initialURL == nil, let workspace = saved?.workspace { open(workspace: workspace) }
        if tabs.isEmpty { newTab(url: stores.settings.values.newPageURL) }

        // Settings that live on each web view are applied to open tabs as they change.
        settingsObserver = stores.settings.$values
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] values in
                MainActor.assumeIsolated { self?.apply(values) }
            }
        ruleListObserver = stores.blockers.$revision.dropFirst().sink { [weak self] _ in
            // The new value arrives before the change is made, so look once it has been.
            Task { @MainActor in if let self { self.updateRuleLists(for: self.stores.settings.values) } }
        }
    }

    /// What the page scripts have built in. They are only made again when it changes.
    private struct ScriptSettings: Equatable {
        let allowsNotifications: Bool
        let defaultAnswer: PermissionDecision
        let answers: [String: PermissionDecision]
        let globalPrivacyControl: Bool

        init(_ settings: BrowserSettings) {
            allowsNotifications = settings.allowNotifications
            defaultAnswer = settings.defaultDecision(for: .notifications)
            answers = settings.sitePermissions.compactMapValues { $0[.notifications] }
            globalPrivacyControl = settings.globalPrivacyControl
        }
    }

    private var scriptSettings: ScriptSettings
    private var blockedKinds: [Bool] = []

    private func apply(_ settings: BrowserSettings) {
        applyShared(settings)
        if blockedKinds != [settings.blockTrackers, settings.blockAds] { updateRuleLists(for: settings) }
        let scripts = ScriptSettings(settings), areScriptsNew = scripts != scriptSettings
        scriptSettings = scripts
        for tab in allTabs {
            if areScriptsNew { installUserScripts(for: settings, in: tab.webView.configuration.userContentController) }
            tab.apply(settings)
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
        installUserScripts(for: stores.settings.values, in: controller)
        return controller
    }

    private func makeTab(url: URL? = nil) -> BrowserTab {
        let own = configuration.copy() as! WKWebViewConfiguration
        own.userContentController = makeContentController()
        return BrowserTab(configuration: own, url: url, isPrivate: isPrivate, stores: stores)
    }

    /// Page scripts are rebuilt when settings change, so the next page load sees them.
    private func installUserScripts(for settings: BrowserSettings, in controller: WKUserContentController) {
        controller.removeAllUserScripts()
        #if os(macOS)
        // iOS stops pages soon after they leave the screen, so there they couldn't keep the promise.
        controller.addUserScript(WebNotifications.userScript(for: settings, isPrivate: isPrivate))
        #endif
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
        blockedKinds = [settings.blockTrackers, settings.blockAds]
        ruleListTask = Task { [weak self, stores] in
            let lists = await stores.blockers.ruleLists(for: settings)
            guard !Task.isCancelled, let self else { return }
            self.ruleLists = lists
            self.allTabs.forEach { $0.ruleLists = lists }
        }
    }

    /// Waits until the rule lists for the current settings are attached.
    private func rulesReady() async { await ruleListTask?.value }

    private var ruleLists: [WKContentRuleList] = []
    private var ruleListTask: Task<Void, Never>?
    private var ruleListObserver: AnyCancellable?

    func tab(for webView: WKWebView?) -> BrowserTab? {
        allTabs.first { $0.webView === webView }
    }

    /// Opens links meant for other apps; the platform's interface decides how.
    var onOpenExternalURL: (@MainActor (_ url: URL, _ source: ExternalLinkSource) -> Void)?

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
        let start = url ?? (select ? stores.settings.values.newPageURL : nil)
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
        guard tabs.contains(where: { $0 === tab }) else {
            // A page in a workspace that isn't on screen closed itself.
            for id in Array(parked.keys) where parked[id]?.tabs.contains(where: { $0 === tab }) == true {
                remember(tab)
                parked[id]?.tabs.removeAll { $0 === tab }
                tab.close()
            }
            return true
        }
        guard tabs.count > 1 else {
            // A workspace stays when its last tab closes. Closing an empty one goes back.
            guard workspaceID != nil else { return false }
            if tab.isBlank {
                open(workspace: nil)
            } else {
                newTab()
                close(tab)
            }
            return true
        }

        remember(tab)
        takeOut(tab)
        tab.close()
        return true
    }

    /// Takes a tab out of the list, selecting another one if need be. There must be another.
    private func takeOut(_ tab: BrowserTab) {
        // The other pane takes the whole window.
        if let split, split.contains(tab.id) {
            self.split = nil
            selectedTabID = split.other(than: tab.id)
        }
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        let wasSelected = tab.id == selectedTabID
        tabs.remove(at: index)
        if wasSelected { select(index: min(index, tabs.count - 1)) }
    }

    /// Downloads still running in any window, private ones included.
    static var runningDownloads: Int {
        DownloadManager.shared.runningCount + openStores.filter(\.isPrivate).reduce(0) { $0 + $1.downloads.runningCount }
    }

    /// Ends every tab when the window closes, keeping them in the recently closed list.
    func closeAll() {
        isClosed = true
        saveWorkspaces()
        // Workspaces are kept, so only the window's own tabs need to be reopened.
        (workspaceID == nil ? tabs : parked[nil]?.tabs ?? []).reversed().forEach(remember)
        allTabs.forEach { $0.close() }
        for id in heldWorkspaces { stores.workspaces.setHolder(nil, of: id) }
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

    // MARK: - Split view

    /// Shows a tab beside the selected one, or a new one. The new pane gets the focus, so the next
    /// page chosen from the panel opens there.
    func openSplit(with tab: BrowserTab? = nil) {
        guard let selected = selectedTab, tab !== selected else { return }
        let other = tab ?? newTab(url: stores.settings.values.newPageURL, select: false)
        split = SplitView(leading: selected.id, trailing: other.id)
        selectedTabID = other.id
    }

    /// Goes back to one page: the one that has the focus.
    func closeSplit() { split = nil }

    func swapSplit() { split?.swap() }

    func selectOtherPane() {
        if let split, let selectedTabID { self.selectedTabID = split.other(than: selectedTabID) }
    }

    // MARK: - Workspaces

    /// Asked to come to the front, when a workspace chosen in another window is open here.
    var onBringForward: (@MainActor () -> Void)?

    private var heldWorkspaces: [Workspace.ID] { ([workspaceID] + parked.keys).compactMap { $0 } }

    /// Shows a workspace, or the window's own tabs for nil. The current tabs stay loaded.
    func open(workspace id: Workspace.ID?) {
        guard id != workspaceID, !isPrivate else { return }
        var saved: SavedWindow?
        if let id {
            guard let workspace = stores.workspaces[id] else { return }
            if let holder = stores.workspaces.holder(of: id), holder !== self {
                if holder.workspaceID == id {
                    holder.onBringForward?()
                    return
                }
                holder.release(workspace: id)
            }
            // Read again, since the other window may just have saved it.
            let current = stores.workspaces[id] ?? workspace
            saved = SavedWindow(tabs: current.tabs, selectedIndex: max(current.selectedIndex, 0))
            stores.workspaces.setHolder(self, of: id)
        }
        if !tabs.isEmpty { parked[workspaceID] = ParkedTabs(tabs: tabs, selectedID: selectedTabID, split: split) }
        split = nil
        saveWorkspaces()
        workspaceID = id
        lastBackgroundTab = nil

        if let ready = parked.removeValue(forKey: id), !ready.tabs.isEmpty {
            tabs = ready.tabs
            let selected = ready.tabs.first { $0.id == ready.selectedID } ?? ready.tabs[0]
            selectedTabID = selected.id
            // A tab of the split may have closed itself in the meantime.
            if let pair = ready.split, pair.contains(selected.id),
               tabs.contains(where: { $0.id == pair.other(than: selected.id) }) { split = pair }
        } else {
            tabs = []
            selectedTabID = nil
            if let saved, !saved.tabs.isEmpty { restore(saved) } else { newTab() }
        }
    }

    /// Makes a workspace and shows it: with the current tabs, or with a new one.
    func newWorkspace(name: String, symbol: String, movingTabs: Bool = false) {
        guard !isPrivate else { return }
        let moved = movingTabs ? tabs : []
        let workspace = stores.workspaces.add(name: name, symbol: symbol)
        if movingTabs {
            // The tabs come along as they are, and the place they were in starts over.
            stores.workspaces.setHolder(self, of: workspace.id)
            parked[workspace.id] = ParkedTabs(tabs: moved, selectedID: selectedTabID)
            split = nil
            tabs = []
        }
        open(workspace: workspace.id)
    }

    /// Selects a tab, switching to its workspace first when that isn't on screen.
    func reveal(_ tab: BrowserTab) {
        if let id = parked.first(where: { $0.value.tabs.contains { $0 === tab } })?.key { open(workspace: id) }
        if tabs.contains(where: { $0 === tab }) { select(tab) }
    }

    /// Moves a tab to another workspace, or to the window's own tabs for nil.
    func move(_ tab: BrowserTab, toWorkspace id: Workspace.ID?) {
        guard id != workspaceID, !isPrivate, tabs.contains(where: { $0 === tab }) else { return }
        let holder = id.map { stores.workspaces.holder(of: $0) } ?? self
        guard holder === self || tab.savedTab != nil else { return }
        if tabs.count == 1 { newTab() }
        takeOut(tab)
        tab.isPinned = false
        if holder === self {
            // Still loaded, so the page moves as it is.
            parked[id, default: ParkedTabs(tabs: [])].tabs.append(tab)
        } else if let id, let saved = tab.savedTab {
            if let holder { holder.adopt(saved, into: id) } else { stores.workspaces.add(saved, to: id) }
            tab.close()
        }
        saveWorkspaces()
    }

    /// Takes in a tab another window moved to a workspace this one holds.
    private func adopt(_ saved: SavedTab, into id: Workspace.ID) {
        let tab = makeTab()
        tab.restore(saved)
        connect(tab)
        if id == workspaceID { tabs.append(tab) } else { parked[id, default: ParkedTabs(tabs: [])].tabs.append(tab) }
        saveWorkspaces()
    }

    /// Records the tabs of every workspace the window holds.
    func saveWorkspaces() {
        for id in heldWorkspaces {
            let set = id == workspaceID ? ParkedTabs(tabs: tabs, selectedID: selectedTabID) : parked[id]
            guard let set else { continue }
            let saved = set.saved
            stores.workspaces.update(id, tabs: saved.tabs, selectedIndex: saved.selectedIndex)
        }
    }

    /// Lets another window have a workspace that isn't on screen here.
    private func release(workspace id: Workspace.ID) {
        saveWorkspaces()
        parked.removeValue(forKey: id)?.tabs.forEach { $0.close() }
    }

    /// Forgets a workspace that is being deleted.
    func discard(workspace id: Workspace.ID) {
        if workspaceID == id { open(workspace: nil) }
        parked.removeValue(forKey: id)?.tabs.forEach { $0.close() }
    }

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

    /// The window's own tabs for the next launch, and the workspace it shows, or nil when there
    /// is nothing worth reopening. The tabs of workspaces are saved with them.
    var savedWindow: SavedWindow? {
        let own = workspaceID == nil ? ParkedTabs(tabs: tabs, selectedID: selectedTabID) : parked[nil]
        var saved = own?.saved ?? SavedWindow(tabs: [], selectedIndex: 0)
        saved.workspace = workspaceID
        return saved.tabs.isEmpty && workspaceID == nil ? nil : saved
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

    /// Adds a tab a page opened. One from a workspace that isn't on screen stays with its opener.
    private func insert(_ child: BrowserTab, openedBy opener: BrowserTab?) {
        for (id, set) in parked {
            guard let index = set.tabs.firstIndex(where: { $0 === opener }) else { continue }
            connect(child)
            parked[id]?.tabs.insert(child, at: max(index + 1, set.tabs.filter(\.isPinned).count))
            return
        }
        insert(child, select: true)
    }

    /// Routes what a tab asks for to the window.
    private func connect(_ tab: BrowserTab) {
        tab.onSessionChange = { [weak self] in self?.onSessionChange?() }
        tab.onRequestNewTab = { [weak self, weak tab] configuration, _ in
            guard let self else { return nil }
            // WebKit's configuration comes with the opener's controller.
            configuration.userContentController = self.makeContentController()
            let child = BrowserTab(configuration: configuration, isPrivate: self.isPrivate, stores: self.stores)
            child.isOpenedByPage = true
            self.insert(child, openedBy: tab)
            return child.webView
        }
        tab.whenReady = { [weak self] in await self?.rulesReady() }
        tab.ruleLists = ruleLists
        tab.store = self
        tab.downloads = downloads
        if isPrivate {
            tab.privateZoom = privateZoom
            tab.onPrivateZoomChange = { [weak self] in
                guard let self else { return }
                self.allTabs.forEach { $0.applyZoom(self.stores.settings.values) }
            }
        }
        #if os(macOS)
        tab.onChooseFiles = { [weak self] parameters, answer in
            guard let choose = self?.onChooseFiles else { return answer(nil) }
            choose(parameters, answer)
        }
        #endif
        tab.onOpenExternalURL = { [weak self] in self?.onOpenExternalURL?($0, $1) }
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
        configuration.websiteDataStore = isPrivate ? .nonPersistent() : BrowsingData.websiteData
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.applicationNameForUserAgent = UserAgent.applicationName
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        #endif
        return configuration
    }
}

/// Two tabs side by side.
struct SplitView: Equatable {
    private(set) var leading: BrowserTab.ID
    private(set) var trailing: BrowserTab.ID

    init(leading: BrowserTab.ID, trailing: BrowserTab.ID) {
        (self.leading, self.trailing) = (leading, trailing)
    }

    func contains(_ id: BrowserTab.ID) -> Bool { id == leading || id == trailing }
    func other(than id: BrowserTab.ID) -> BrowserTab.ID { id == leading ? trailing : leading }

    mutating func replace(_ old: BrowserTab.ID, with new: BrowserTab.ID) {
        if leading == old { leading = new } else { trailing = new }
    }

    mutating func swap() { (leading, trailing) = (trailing, leading) }
}

/// The tabs of a workspace that isn't on screen.
@MainActor
private struct ParkedTabs {
    var tabs: [BrowserTab]
    var selectedID: BrowserTab.ID?
    var split: SplitView?

    var saved: SavedWindow {
        let saved = tabs.compactMap { tab in tab.savedTab.map { (id: tab.id, tab: $0) } }
        return SavedWindow(tabs: saved.map(\.tab), selectedIndex: saved.firstIndex { $0.id == selectedID } ?? 0)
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
