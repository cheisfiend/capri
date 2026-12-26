import XCTest

@MainActor
final class WorkspaceTests: CapriTestCase {
    private func url(_ name: String) -> URL { URL(string: "http://localhost:1/\(name)")! }
    private func names(_ tabs: [BrowserTab]) -> [String] { tabs.map { $0.displayURL?.lastPathComponent ?? "" } }
    private func names(_ tabs: [SavedTab]?) -> [String] { (tabs ?? []).map { $0.url?.lastPathComponent ?? "" } }
    private var store: WorkspaceStore { .shared }

    func testSwitchingKeepsPagesLoaded() {
        let window = TabStore(initialURL: url("own"))
        let own = window.tabs[0]
        window.newWorkspace(name: "  Work ", symbol: "briefcase")
        XCTAssertEqual(store.workspaces.map(\.name), ["Work"])
        XCTAssertTrue(window.selectedTab?.isBlank == true, "A new workspace starts with an empty tab")
        window.selectedTab?.load(url("work"))
        let work = window.tabs[0]

        window.open(workspace: nil)
        XCTAssertTrue(window.tabs[0] === own)
        XCTAssertTrue(window.tab(for: work.webView) === work, "Pages in other workspaces still reach their tab")
        window.open(workspace: store.workspaces[0].id)
        XCTAssertTrue(window.tabs[0] === work)
        XCTAssertEqual(names(store.workspaces[0].tabs), ["work"])
    }

    func testWorkspacesComeBackAfterARestart() {
        let window = TabStore(initialURL: url("own"))
        window.newWorkspace(name: "Work", symbol: "briefcase")
        window.selectedTab?.load(url("1"))
        window.newTab(url: url("2"))
        window.setPinned(true, window.tabs[0])
        window.saveWorkspaces()
        let saved = window.savedWindow
        XCTAssertEqual(names(saved?.tabs), ["own"], "The window only saves its own tabs")
        window.closeAll()
        PendingSaves.flushAll()

        WorkspaceStore.shared = WorkspaceStore(folder: folder)
        let next = TabStore(restoring: saved)
        XCTAssertEqual(next.workspaceID, store.workspaces.first?.id)
        XCTAssertEqual(names(next.tabs), ["1", "2"])
        XCTAssertEqual(next.selectedIndex, 1)
        XCTAssertEqual(next.pinnedTabs.count, 1)
        next.open(workspace: nil)
        XCTAssertEqual(names(next.tabs), ["own"])
    }

    func testAWindowWhoseWorkspaceIsGoneStillHasATab() {
        let window = TabStore(restoring: SavedWindow(tabs: [], selectedIndex: 0, workspace: UUID()))
        XCTAssertEqual(window.tabs.count, 1)
        XCTAssertNil(window.workspaceID)
        XCTAssertNotNil(window.selectedTab)
    }

    func testMovingTheCurrentTabsIntoAWorkspace() {
        let window = TabStore(initialURL: url("a"))
        window.newTab(url: url("b"))
        let tabs = window.tabs
        window.newWorkspace(name: "Trip", symbol: "airplane", movingTabs: true)
        XCTAssertEqual(window.tabs.map(\.id), tabs.map(\.id))
        XCTAssertTrue(window.selectedTab === tabs[1])
        window.open(workspace: nil)
        XCTAssertEqual(window.tabs.count, 1)
        XCTAssertTrue(window.selectedTab?.isBlank == true)
    }

    func testAWorkspaceIsOpenInOneWindowAtATime() {
        let first = TabStore(initialURL: url("a")), second = TabStore(initialURL: url("b"))
        first.newWorkspace(name: "Work", symbol: "briefcase")
        first.selectedTab?.load(url("work"))
        let id = store.workspaces[0].id
        var cameForward = 0
        first.onBringForward = { cameForward += 1 }

        second.open(workspace: id)
        XCTAssertNil(second.workspaceID)
        XCTAssertEqual(cameForward, 1, "The window that shows it comes to the front instead")

        first.open(workspace: nil)
        second.open(workspace: id)
        XCTAssertEqual(second.workspaceID, id)
        XCTAssertEqual(names(second.tabs), ["work"])
        XCTAssertEqual(first.allTabs.count, 1, "The first window let go of it")

        second.closeAll()
        first.open(workspace: id)
        XCTAssertEqual(names(first.tabs), ["work"])
    }

    func testDeletingAWorkspaceGoesBackToTheWindowsTabs() {
        let window = TabStore(initialURL: url("own"))
        window.newWorkspace(name: "Work", symbol: "briefcase")
        window.selectedTab?.load(url("work"))
        store.remove(store.workspaces[0].id)
        XCTAssertTrue(store.workspaces.isEmpty)
        XCTAssertNil(window.workspaceID)
        XCTAssertEqual(names(window.allTabs), ["own"])
    }

    func testClosingTheLastTabOfAWorkspace() {
        let window = TabStore(initialURL: url("own"))
        window.newWorkspace(name: "Work", symbol: "briefcase")
        window.selectedTab?.load(url("work"))
        XCTAssertTrue(window.close(window.tabs[0]), "The window stays open")
        XCTAssertEqual(window.tabs.count, 1)
        XCTAssertTrue(window.selectedTab?.isBlank == true)
        XCTAssertTrue(window.close(window.tabs[0]))
        XCTAssertNil(window.workspaceID, "Closing the empty tab leaves the workspace")
        XCTAssertEqual(store.workspaces.count, 1)
    }

    func testMovingATab() {
        let window = TabStore(initialURL: url("a"))
        window.newWorkspace(name: "Work", symbol: "briefcase")
        window.selectedTab?.load(url("work"))
        window.open(workspace: nil)
        let moved = window.newTab(url: url("b")), id = store.workspaces[0].id
        window.move(moved, toWorkspace: id)
        XCTAssertEqual(names(window.tabs), ["a"])
        XCTAssertEqual(names(store[id]?.tabs), ["work", "b"])
        window.reveal(moved)
        XCTAssertEqual(window.workspaceID, id)
        XCTAssertTrue(window.selectedTab === moved)

        // To one no window has open, and one another window has.
        let other = store.add(name: "Other")
        window.move(moved, toWorkspace: other.id)
        XCTAssertEqual(names(store[other.id]?.tabs), ["b"])
        let second = TabStore(initialURL: url("c"))
        second.move(second.newTab(url: url("d")), toWorkspace: id)
        XCTAssertEqual(names(window.tabs), ["work", "d"])
    }

    func testPrivateWindowsHaveNoWorkspaces() {
        let window = TabStore(initialURL: url("a"), isPrivate: true)
        window.newWorkspace(name: "Secret", symbol: "heart")
        XCTAssertTrue(store.workspaces.isEmpty)
        let shared = store.add(name: "Work")
        window.open(workspace: shared.id)
        XCTAssertNil(window.workspaceID)
        window.move(window.tabs[0], toWorkspace: shared.id)
        XCTAssertEqual(store[shared.id]?.tabs, [])
    }

    func testADeletedWorkspaceComesBackWithItsTabs() throws {
        let store = WorkspaceStore.shared, tabs = TabStore()
        let first = store.add(name: "First"), second = store.add(name: "Second")
        tabs.open(workspace: first.id)
        tabs.selectedTab?.load(URL(string: "https://capri.invalid/a")!)
        let removed = try XCTUnwrap(store.remove(first.id))
        XCTAssertNil(tabs.workspaceID)
        XCTAssertEqual(removed.workspace.tabs.map(\.url), [URL(string: "https://capri.invalid/a")!], "As they were at that moment")
        store.restore(removed.workspace, at: removed.index)
        XCTAssertEqual(store.workspaces.map(\.id), [first.id, second.id])
        tabs.open(workspace: first.id)
        XCTAssertEqual(tabs.tabs.map(\.url), [URL(string: "https://capri.invalid/a")!])
        tabs.closeAll()
        XCTAssertNil(store.remove(UUID()))
    }
}
