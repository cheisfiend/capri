import Foundation
import WebKit

/// The ordered list of tabs in one browser window, and which one is selected.
///
/// Platform independent: the macOS window wraps it, and a future iOS app can too.
@MainActor
final class TabStore: ObservableObject {

    @Published private(set) var tabs: [BrowserTab] = []
    @Published private(set) var selectedTabID: BrowserTab.ID?

    /// Shared by every tab so they use the same cookies, cache and process pool.
    let configuration: WKWebViewConfiguration

    var selectedTab: BrowserTab? {
        tabs.first { $0.id == selectedTabID }
    }

    var selectedIndex: Int? {
        tabs.firstIndex { $0.id == selectedTabID }
    }

    init(initialURL: URL? = nil) {
        configuration = TabStore.makeConfiguration()
        newTab(url: initialURL)
    }

    // MARK: - Tabs

    /// Opens a new tab after the selected one.
    @discardableResult
    func newTab(url: URL? = nil, select: Bool = true) -> BrowserTab {
        insert(BrowserTab(configuration: configuration, url: url), select: select)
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
        tab.webView.stopLoading()
        tabs.remove(at: index)

        if wasSelected {
            select(index: min(index, tabs.count - 1))
        }
        return true
    }

    func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        tabs.move(fromOffsets: source, toOffset: destination)
    }

    // MARK: - Private

    @discardableResult
    private func insert(_ tab: BrowserTab, select: Bool) -> BrowserTab {
        tab.onRequestNewTab = { [weak self] configuration, _ in
            guard let self else { return nil }
            let child = BrowserTab(configuration: configuration)
            self.insert(child, select: true)
            return child.webView
        }
        tab.onRequestClose = { [weak self, weak tab] in
            guard let self, let tab else { return }
            self.close(tab)
        }

        let position = selectedIndex.map { $0 + 1 } ?? tabs.endIndex
        tabs.insert(tab, at: position)
        if select || selectedTabID == nil {
            selectedTabID = tab.id
        }
        return tab
    }

    private static func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.preferences.isElementFullscreenEnabled = true
        // Present as Safari so sites serve their full desktop experience.
        configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        return configuration
    }
}
