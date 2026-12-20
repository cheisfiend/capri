import Foundation
import WebKit

/// Removes what browsing leaves behind: history, website data (cookies, caches, storage),
/// saved site icons and recently closed tabs.
@MainActor
enum BrowsingData {

    /// Every kind of website data WebKit keeps.
    static var allWebsiteDataTypes: Set<String> { WKWebsiteDataStore.allWebsiteDataTypes() }

    /// Removes all cookies, caches and site storage for every website.
    static func removeAllWebsiteData() async {
        await WKWebsiteDataStore.default().removeData(ofTypes: allWebsiteDataTypes, modifiedSince: .distantPast)
    }

    /// Removes caches only, keeping sign-ins and site storage.
    static func removeCaches() async {
        let caches: Set<String> = [
            WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeFetchCache, WKWebsiteDataTypeOfflineWebApplicationCache,
        ]
        await WKWebsiteDataStore.default().removeData(ofTypes: caches, modifiedSince: .distantPast)
    }

    /// Erases everything except bookmarks and settings.
    static func eraseAll() async {
        HistoryStore.shared.clear(since: nil)
        FaviconStore.shared.removeAll()
        ClosedTabList.shared.removeAll()
        await removeAllWebsiteData()
    }
}
