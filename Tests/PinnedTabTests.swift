import XCTest

@MainActor
final class PinnedTabTests: CapriTestCase {
    private func url(_ name: String) -> URL { URL(string: "http://localhost:1/\(name)")! }
    private func names(_ tabs: [BrowserTab]) -> String { tabs.map { $0.url?.lastPathComponent ?? "-" }.joined() }

    private func store(_ names: String) -> TabStore {
        TabStore(isPrivate: true, restoring: SavedWindow(tabs: names.map { SavedTab(url: url(String($0)), title: String($0)) }, selectedIndex: 0))
    }

    func testPinnedTabsStayInFront() {
        let store = store("abcd")
        store.setPinned(true, store.tabs[2])
        store.setPinned(true, store.tabs[2])
        XCTAssertEqual(names(store.pinnedTabs), "cb")
        XCTAssertEqual(names(store.tabs), "cbad")
        store.select(index: 0)
        store.newTab(url: url("e"))
        XCTAssertEqual(names(store.tabs), "cbead", "A new tab never lands among the pinned ones")
        store.setPinned(false, store.tabs[0])
        XCTAssertEqual(names(store.pinnedTabs), "b")
        XCTAssertEqual(names(store.tabs), "bcead")
    }

    func testDraggingReordersPinsAndUnpins() {
        let store = store("abcd")
        store.move(store.tabs[0], to: store.tabs[2])
        XCTAssertEqual(names(store.tabs), "bcad")
        store.move(store.tabs[3], to: store.tabs[0])
        XCTAssertEqual(names(store.tabs), "dbca")
        store.setPinned(true, store.tabs[0])
        store.move(store.tabs[2], to: store.tabs[0])
        XCTAssertEqual(names(store.pinnedTabs), "cd", "Dropping on a pinned tab pins")
        store.move(store.tabs[0], to: store.tabs[2])
        XCTAssertEqual(names(store.pinnedTabs), "d")
        XCTAssertEqual(names(store.tabs), "dcba", "Dropping on another tab unpins")
        store.moveToEnd(store.tabs[0])
        XCTAssertEqual(names(store.pinnedTabs), "")
        XCTAssertEqual(names(store.tabs), "cbad")
    }

    func testPinnedTabsAreRestoredFirst() {
        let store = store("abc")
        store.setPinned(true, store.tabs[1])
        let saved = store.savedWindow!
        XCTAssertEqual(saved.tabs.map(\.isPinned), [true, false, false])
        let restored = TabStore(isPrivate: true, restoring: saved)
        XCTAssertEqual(names(restored.pinnedTabs), "b")
        XCTAssertEqual(restored.selectedTab?.url, store.selectedTab?.url)
    }

    func testSessionsFromBeforePinningStillOpen() throws {
        let old = #"[{"tabs":[{"url":"http:\/\/localhost:1\/a","title":"A"}],"selectedIndex":0}]"#
        try Data(old.utf8).write(to: folder.appendingPathComponent("Session.json"))
        XCTAssertEqual(SessionStore(folder: folder).takeNextWindow()?.tabs, [SavedTab(url: url("a"), title: "A")])
    }

    func testPinnedTabsOutliveTheLastWindowAndTheSession() {
        let pinned = SavedTab(url: url("p"), title: "P", isPinned: true)
        let window = SavedWindow(tabs: [pinned, SavedTab(url: url("a"), title: "A")], selectedIndex: 1)
        let store = SessionStore(folder: folder), a = NSObject(), b = NSObject()
        store.register(a) { window }
        store.register(b) { window }
        store.unregister(a)
        XCTAssertNil(store.takeNextWindow(), "The other window still has its own")
        store.unregister(b)
        XCTAssertEqual(store.takeNextWindow()?.tabs, [pinned])

        store.register(a) { window }
        SettingsStore.shared.values.restoreSession = false
        store.saveNow()
        let next = SessionStore(folder: folder).takeNextWindow()
        XCTAssertEqual(next?.tabs, [pinned])
        let reopened = TabStore(isPrivate: true, restoring: next)
        XCTAssertEqual(reopened.tabs.count, 2)
        XCTAssertEqual(reopened.selectedTab?.isBlank, true, "A new tab opens beside the pinned ones")

        SettingsStore.shared.values.clearHistoryOnQuit = true
        store.saveNow()
        XCTAssertNil(SessionStore(folder: folder).takeNextWindow())
    }

    func testTabSearch() {
        let store = store("abc")
        store.tabs[1].open(.history)
        XCTAssertEqual(names(store.search("")), "abc")
        XCTAssertEqual(store.search("hist").first?.internalPage, .history)
        XCTAssertEqual(store.search("localhost").count, 2)
        XCTAssertTrue(store.search("zzz").isEmpty)
    }
}
