import Foundation

/// Everything a window's tabs read and write that outlives them, in one value, so tests and
/// previews can hand a window its own set.
@MainActor
struct BrowserStores {
    var settings: SettingsStore
    var history: HistoryStore
    var icons: FaviconStore
    var workspaces: WorkspaceStore
    var closedTabs: ClosedTabList
    var downloads: DownloadManager
    var blockers: ContentBlockers

    /// The ones the app uses.
    static var shared: BrowserStores {
        BrowserStores(settings: .shared, history: .shared, icons: .shared, workspaces: .shared,
                      closedTabs: .shared, downloads: .shared, blockers: .shared)
    }

    /// The same for a private window, whose closed tabs and downloads are its own.
    var forPrivateWindow: BrowserStores {
        var stores = self
        stores.closedTabs = ClosedTabList()
        stores.downloads = DownloadManager()
        return stores
    }
}
