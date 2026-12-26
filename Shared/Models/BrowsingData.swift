import Foundation
import WebKit

/// Removes what browsing leaves behind: history, website data (cookies, caches, storage),
/// saved site icons and recently closed tabs.
@MainActor
enum BrowsingData {

    /// Where websites keep their cookies and storage, outside private windows. Tests use another one.
    static var websiteData = WKWebsiteDataStore.default()

    /// Every kind of website data WebKit keeps.
    static var allWebsiteDataTypes: Set<String> { WKWebsiteDataStore.allWebsiteDataTypes() }

    /// Removes all cookies, caches and site storage for every website.
    static func removeAllWebsiteData() async {
        await websiteData.removeData(ofTypes: allWebsiteDataTypes, modifiedSince: .distantPast)
    }

    /// Removes caches only, keeping sign-ins and site storage.
    static func removeCaches() async {
        let caches: Set<String> = [
            WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeFetchCache, WKWebsiteDataTypeOfflineWebApplicationCache,
        ]
        await websiteData.removeData(ofTypes: caches, modifiedSince: .distantPast)
    }

    /// Removes history since the given date, or all of it when nil, along with the recently
    /// closed tabs, finished downloads and site icons that would still show where the user has been.
    static func clearHistory(since date: Date?) {
        HistoryStore.shared.clear(since: date)
        ClosedTabList.shared.removeAll(since: date)
        if date == nil {
            DownloadManager.shared.clearFinished()
            FaviconStore.shared.removeAll(exceptFor: BookmarkStore.shared.allBookmarks.compactMap(\.url))
        } else {
            forgetUnusedIcons()
        }
    }

    /// Removes single visits.
    static func removeVisits(_ ids: Set<HistoryEntry.ID>) {
        HistoryStore.shared.remove(ids)
        forgetUnusedIcons()
    }

    /// Drops the icons of sites that are in nothing Capri still keeps, since they name the site.
    static func forgetUnusedIcons() {
        let tabs = TabStore.openStores.filter { !$0.isPrivate }.flatMap(\.allTabs).compactMap(\.url)
        let workspaces = WorkspaceStore.shared.workspaces.flatMap(\.tabs).compactMap(\.url)
        let closed = ClosedTabList.shared.items.map(\.url)
        let bookmarks = BookmarkStore.shared.allBookmarks.compactMap(\.url)
        FaviconStore.shared.prune(keeping: HistoryStore.shared.entries.map(\.url) + tabs + workspaces + closed + bookmarks)
    }

    /// Erases everything except bookmarks and settings.
    static func eraseAll() async {
        eraseRecords()
        await removeAllWebsiteData()
        // Pages stay open while website data is removed, so clear what they added meanwhile.
        eraseRecords()
    }

    private static func eraseRecords() {
        clearHistory(since: nil)
        FaviconStore.shared.removeAll()
        SessionStore.shared.saveNow()
        clearAppNetworkData()
        iconGeneration += 1
    }

    /// Changes when everything is erased, so an icon that was still downloading isn't saved.
    private(set) static var iconGeneration = 0

    /// Empties the app's own cookie store and cache. Capri doesn't use them, but versions
    /// before 0.2 put site icons and their cookies there.
    static func clearAppNetworkData() {
        URLCache.shared.removeAllCachedResponses()
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
    }
}
