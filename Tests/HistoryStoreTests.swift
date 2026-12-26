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

    func testIconsOfTheSitesVisitedLongestAgoGoFirst() {
        let store = FaviconStore(folder: folder)
        func page(_ number: Int) -> URL { URL(string: "https://site\(number).example")! }
        for number in 0..<FaviconStore.limit { store.save(Data([1]), forPageAt: page(number)) }
        store.save(Data([1]), forPageAt: page(0))
        store.save(Data([1]), forPageAt: page(-1))
        XCTAssertEqual(store.icons.count, FaviconStore.limit)
        XCTAssertNotNil(store.iconData(for: page(0)), "Visited again just now")
        XCTAssertNil(store.iconData(for: page(1)))

        PendingSaves.flushAll()
        let next = FaviconStore(folder: folder)
        XCTAssertEqual(next.icons.count, FaviconStore.limit)
        next.save(Data([1]), forPageAt: page(-2))
        XCTAssertNil(next.iconData(for: page(2)), "The order is kept between launches")
        XCTAssertNotNil(next.iconData(for: page(0)))
    }

    func testIconsFromBefore071AreKept() throws {
        try JSONEncoder().encode(["a.example": Data([1])]).write(to: folder.appendingPathComponent("Favicons.json"))
        XCTAssertEqual(FaviconStore(folder: folder).icons, ["a.example": Data([1])])
    }

    func testVisitsAreGroupedByDay() throws {
        let calendar = Calendar.current, noon = try XCTUnwrap(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: .now))
        let entries = [0, 0, 1, 3, 90].map { days in
            HistoryEntry(url: URL(string: "https://a.example/\(days)")!, title: "", visitedAt: calendar.date(byAdding: .day, value: -days, to: noon)!)
        }
        let sections = HistorySection.group(entries)
        XCTAssertEqual(sections.map(\.entries.count), [2, 1, 1, 1])
        XCTAssertEqual(sections[0].kind, .today)
        XCTAssertEqual(sections[1].kind, .yesterday)
        XCTAssertEqual(sections.map(\.kind.showsDate), [false, false, false, true])
        XCTAssertEqual(HistoryStore.search("/90", in: entries).count, 1)
    }

    func testErasingEverythingKeepsOnlyBookmarksAndSettings() async throws {
        let server = try await TestServer(pages: ["/a": .init(body: "<title>Alpha</title>", headers: ["Content-Type": "text/html", "Set-Cookie": "id=1"])])
        let store = TabStore(initialURL: server.url("/a"))
        await wait("the page") { store.tabs[0].title == "Alpha" }
        let cookies = store.configuration.websiteDataStore.httpCookieStore
        let before = await cookies.allCookies()
        XCTAssertEqual(before.map(\.name), ["id"])
        SettingsStore.shared.values.appearance = .dark
        let bookmark = BookmarkStore.shared.addBookmark(title: "Kept", url: URL(string: "https://kept.example")!)
        defer { BookmarkStore.shared.delete([bookmark]) }
        FaviconStore.shared.save(Data([1]), forPageAt: server.url("/a"))
        store.closeAll()
        XCTAssertEqual(ClosedTabList.shared.items.count, 1)

        await BrowsingData.eraseAll()
        let after = await cookies.allCookies()
        XCTAssertTrue(after.isEmpty)
        XCTAssertTrue(HistoryStore.shared.entries.isEmpty)
        XCTAssertTrue(ClosedTabList.shared.items.isEmpty)
        XCTAssertTrue(FaviconStore.shared.icons.isEmpty)
        XCTAssertNotNil(BookmarkStore.shared.node(bookmark))
        XCTAssertEqual(SettingsStore.shared.values.appearance, .dark)
    }
}
