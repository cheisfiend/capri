import XCTest

@MainActor
final class SplitViewTests: CapriTestCase {
    private func url(_ name: String) -> URL { URL(string: "http://localhost:1/\(name)")! }

    /// A window with three tabs, the first selected.
    private func window() -> TabStore {
        let store = TabStore(initialURL: url("a"), isPrivate: true)
        store.newTab(url: url("b"), select: false)
        store.newTab(url: url("c"), select: false)
        return store
    }

    func testTheNextTabChosenFillsTheNewPane() {
        let store = window(), tabs = store.tabs
        store.openSplit()
        XCTAssertEqual(store.split?.leading, tabs[0].id)
        XCTAssertTrue(store.selectedTab?.isBlank == true)
        store.select(tabs[2])
        XCTAssertEqual(store.split, SplitView(leading: tabs[0].id, trailing: tabs[2].id))
        XCTAssertEqual(store.tabs.map(\.id), tabs.map(\.id), "The empty tab is gone")
    }

    func testSwappingAndMovingTheFocus() {
        let store = window(), tabs = store.tabs
        store.openSplit(with: tabs[1])
        XCTAssertTrue(store.selectedTab === tabs[1])
        store.swapSplit()
        XCTAssertEqual(store.split, SplitView(leading: tabs[1].id, trailing: tabs[0].id))
        store.selectOtherPane()
        XCTAssertTrue(store.selectedTab === tabs[0])
        store.select(tabs[2])
        XCTAssertEqual(store.split, SplitView(leading: tabs[1].id, trailing: tabs[2].id), "Only the pane with the focus changes")
        store.closeSplit()
        XCTAssertTrue(store.selectedTab === tabs[2])
    }

    func testClosingOnePaneLeavesTheOther() {
        for closed in 0...1 {
            let store = window(), tabs = store.tabs
            store.openSplit(with: tabs[1])
            store.close(tabs[closed])
            XCTAssertNil(store.split)
            XCTAssertTrue(store.selectedTab === tabs[1 - closed])
        }
    }

    func testClosingAnotherTabKeepsTheSplit() {
        let store = window(), tabs = store.tabs
        store.openSplit(with: tabs[1])
        store.close(tabs[2])
        XCTAssertEqual(store.split, SplitView(leading: tabs[0].id, trailing: tabs[1].id))
    }

    func testATabCannotBeBesideItself() {
        let store = window()
        store.openSplit(with: store.selectedTab)
        XCTAssertNil(store.split)
    }

    func testASplitWaitsInItsWorkspace() {
        let store = TabStore(initialURL: url("a"))
        store.openSplit(with: store.newTab(url: url("b"), select: false))
        let split = store.split
        store.newWorkspace(name: "Work", symbol: "briefcase")
        XCTAssertNil(store.split)
        store.open(workspace: nil)
        XCTAssertNotNil(split)
        XCTAssertEqual(store.split, split)
    }
}
