import XCTest

@MainActor
final class HistoryStoreTests: CapriTestCase {

    func testRemovingVisitsForgetsTheIconsOfTheirSites() {
        let icon = Data([1]), store = HistoryStore.shared
        let ids = ["https://gone.example/a", "https://stays.example/a", "https://stays.example/b"].map { address in
            let url = URL(string: address)!
            FaviconStore.shared.save(icon, forPageAt: url)
            return store.recordVisit(url: url, title: "")
        }
        BrowsingData.removeVisits([ids[0], ids[1]])
        XCTAssertEqual(Array(FaviconStore.shared.icons.keys), ["stays.example"])
        BrowsingData.clearHistory(since: .now.addingTimeInterval(-60))
        XCTAssertTrue(FaviconStore.shared.icons.isEmpty)
    }
    private func url(_ path: String) -> URL { URL(string: "https://example.com/\(path)")! }

    func testVisitsSurviveReloadNewestFirst() {
        let store = HistoryStore(folder: folder)
        store.recordVisit(url: url("a"), title: "A")
        store.recordVisit(url: url("b"), title: "")
        store.flush()
        let reloaded = HistoryStore(folder: folder)
        XCTAssertEqual(reloaded.entries.map(\.url), [url("b"), url("a")])
        XCTAssertEqual(reloaded.entries.map(\.displayTitle), ["example.com/b", "A"])
        XCTAssertEqual(reloaded.entries.map(\.id), store.entries.map(\.id))
    }

    func testReloadUpdatesTheLastVisit() {
        let store = HistoryStore(folder: folder)
        let first = store.recordVisit(url: url("a"), title: "Old")
        XCTAssertEqual(store.recordVisit(url: url("a"), title: "New"), first)
        XCTAssertEqual(store.entries.map(\.title), ["New"])
    }

    func testRecentPagesAreUnique() {
        let store = HistoryStore(folder: folder)
        for path in ["a", "b", "a", "c"] { store.recordVisit(url: url(path), title: path) }
        XCTAssertEqual(store.recentPages(limit: 2).map(\.title), ["c", "a"])
        XCTAssertEqual(store.search(" EXAMPLE.com/b ").map(\.title), ["b"])
    }

    func testClearing() {
        let store = HistoryStore(folder: folder)
        store.recordVisit(url: url("a"), title: "a")
        store.clear(since: .now.addingTimeInterval(60))
        XCTAssertEqual(store.entries.count, 1)
        store.clear(since: .now.addingTimeInterval(-60))
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertTrue(HistoryStore(folder: folder).entries.isEmpty)
    }

    func testClearingAllHistoryLeavesNoTraces() {
        let bookmarked = URL(string: "https://kept.example/")!
        BookmarkStore.shared.addBookmark(title: "Kept", url: bookmarked)
        FaviconStore.shared.save(Data([1]), forPageAt: bookmarked)
        FaviconStore.shared.save(Data([2]), forPageAt: url("a"))
        HistoryStore.shared.recordVisit(url: url("a"), title: "a")
        ClosedTabList.shared.add(ClosedTab(url: url("a"), title: "a"))

        BrowsingData.clearHistory(since: nil)

        XCTAssertTrue(HistoryStore.shared.entries.isEmpty)
        XCTAssertTrue(ClosedTabList.shared.items.isEmpty)
        XCTAssertEqual(Array(FaviconStore.shared.icons.keys), ["kept.example"])
        BookmarkStore.shared.delete(Set(BookmarkStore.shared.allBookmarks.map(\.id)))
    }

    func testClearingRecentHistoryKeepsOlderClosedTabs() {
        let list = ClosedTabList()
        list.add(ClosedTab(url: url("old"), title: "old", closedAt: .now.addingTimeInterval(-7200)))
        list.add(ClosedTab(url: url("new"), title: "new"))
        list.removeAll(since: .now.addingTimeInterval(-3600))
        XCTAssertEqual(list.items.map(\.title), ["old"])
    }
}
