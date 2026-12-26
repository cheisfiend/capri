import XCTest
@testable import Capri

@MainActor
final class BrowserModelTests: CapriTestCase {
    private let link = URL(string: "https://capri.invalid/link")!

    func testLinksFromOtherAppsNeverJoinPrivateTabs() {
        let model = BrowserModel()
        model.enterPrivate()
        let hidden = model.tabs
        model.newTab()
        model.openFromOtherApp(link)
        XCTAssertFalse(model.isPrivate)
        XCTAssertEqual(model.selectedTab?.url, link)
        XCTAssertFalse(hidden.allTabs.contains { $0.url == link })

        // The private tabs are still there to go back to.
        model.enterPrivate()
        XCTAssertTrue(model.tabs === hidden)
        XCTAssertEqual(hidden.tabs.count, 2)
        model.leavePrivate()
        XCTAssertFalse(model.isPrivate)
        model.enterPrivate()
        XCTAssertFalse(model.tabs === hidden, "Leaving ends them")
        model.leavePrivate()

        model.openFromOtherApp(URL(string: "file:///etc/hosts")!)
        XCTAssertEqual(model.selectedTab?.url, link)
    }

    func testThereIsAlwaysATab() {
        let model = BrowserModel()
        while model.tabs.tabs.count > 1 { model.closeSelectedTab() }
        model.closeSelectedTab()
        XCTAssertEqual(model.tabs.tabs.count, 1)
        model.enterPrivate()
        model.closeSelectedTab()
        XCTAssertFalse(model.isPrivate, "Closing the last private tab leaves private browsing")
    }

    func testPagesHaveToAskBeforeOpeningApps() {
        let model = BrowserModel()
        model.tabs.onOpenExternalURL?(URL(string: "tel:123")!, .page(host: "www.a.example", isClick: false))
        XCTAssertEqual(model.externalLink?.host, "a.example")
        model.tabs.onOpenExternalURL?(URL(string: "other:1")!, .page(host: "b.example", isClick: true))
        XCTAssertEqual(model.externalLink?.host, "a.example", "One question at a time")
    }

    func testAPageLoadsAndIsRemembered() async throws {
        let server = try await TestServer(pages: ["/a": .init(body: "<title>Alpha</title>")])
        let model = BrowserModel()
        model.open(server.url("/a"))
        await wait("the page", timeout: 30) { model.selectedTab?.title == "Alpha" }
        XCTAssertEqual(HistoryStore.shared.entries.map(\.url), [server.url("/a")])
        model.toggleBookmark()
        XCTAssertTrue(BookmarkStore.shared.isBookmarked(server.url("/a")))
        model.toggleBookmark()
        XCTAssertFalse(BookmarkStore.shared.isBookmarked(server.url("/a")))
    }
}
