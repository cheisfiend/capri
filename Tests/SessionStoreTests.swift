import XCTest

@MainActor
final class SessionStoreTests: CapriTestCase {
    private func url(_ name: String) -> URL { URL(string: "http://localhost:1/\(name)")! }

    private func window(_ names: String..., selected: Int = 0) -> SavedWindow {
        SavedWindow(tabs: names.map { SavedTab(url: url($0), title: $0) }, selectedIndex: selected, frame: "0 0 9 9")
    }

    func testWindowsComeBackOnceInOrder() {
        let first = SessionStore(folder: folder), a = NSObject(), b = NSObject(), c = NSObject()
        first.register(a) { self.window("1", "2", selected: 1) }
        first.register(b) { nil }
        first.register(c) { self.window("3") }
        first.saveNow()

        let next = SessionStore(folder: folder)
        XCTAssertEqual(next.takeNextWindow(), window("1", "2", selected: 1))
        next.saveNow()
        XCTAssertEqual(SessionStore(folder: folder).takeNextWindow(), window("3"), "Windows not reopened yet are kept")
        XCTAssertEqual(next.takeNextWindow(), window("3"))
        XCTAssertNil(next.takeNextWindow())
    }

    func testClosedWindowsAreLeftOut() {
        let store = SessionStore(folder: folder), a = NSObject(), b = NSObject()
        store.register(a) { self.window("1") }
        store.register(b) { self.window("2") }
        store.unregister(a)
        store.saveNow()
        XCTAssertEqual(SessionStore(folder: folder).takeNextWindow(), window("2"))
    }

    func testTheFrontWindowComesBackFirst() {
        let store = SessionStore(folder: folder), a = NSObject(), b = NSObject()
        store.register(a) { self.window("1") }
        store.register(b) { self.window("2") }
        store.moveToFront(b)
        store.saveNow()
        XCTAssertEqual(SessionStore(folder: folder).takeNextWindow(), window("2"))
    }

    func testNothingIsKeptWhenTurnedOffOrHistoryIsCleared() {
        for turnOff in [{ (s: inout BrowserSettings) in s.restoreSession = false },
                        { (s: inout BrowserSettings) in s.clearHistoryOnQuit = true }] {
            SettingsStore.shared.values = BrowserSettings()
            let store = SessionStore(folder: folder), a = NSObject()
            store.register(a) { self.window("1") }
            store.saveNow()
            let file = folder.appendingPathComponent("Session.json").path
            XCTAssertTrue(FileManager.default.fileExists(atPath: file))
            turnOff(&SettingsStore.shared.values)
            store.saveNow()
            XCTAssertFalse(FileManager.default.fileExists(atPath: file))
        }
    }

    func testRestoredTabsLoadOnlyWhenSelected() async throws {
        let server = try await TestServer(pages: ["/a": .init(body: "<title>Alpha</title>"), "/b": .init(body: "<title>Beta</title>")])
        let saved = SavedWindow(tabs: [
            SavedTab(url: server.url("/a"), title: "Old A"),
            SavedTab(url: server.url("/b"), title: "Old B"),
            SavedTab(url: nil, page: .history),
        ], selectedIndex: 1)
        let store = TabStore(isPrivate: true, restoring: saved)
        XCTAssertEqual(store.tabs.map(\.displayTitle), ["Old A", "Old B", "History"])
        XCTAssertEqual(store.savedWindow, saved, "Saving again before pages load loses nothing")

        await wait("the selected tab") { store.tabs[1].title == "Beta" }
        XCTAssertFalse(server.requestedPaths.contains("/a"))
        store.select(index: 0)
        await wait("the other tab") { store.tabs[0].title == "Alpha" }
    }

    func testBlankTabsAreNotSaved() {
        let store = TabStore(isPrivate: true)
        XCTAssertNil(store.savedWindow)
        store.newTab(url: url("x"))
        XCTAssertEqual(store.savedWindow?.tabs.map(\.url), [url("x")])
        XCTAssertEqual(store.savedWindow?.selectedIndex, 0)
    }
}
