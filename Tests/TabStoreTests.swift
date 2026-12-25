import WebKit
import XCTest

@MainActor
final class TabStoreTests: CapriTestCase {
    private func url(_ name: String) -> URL { URL(string: "http://localhost:1/\(name)")! }
    private func names(_ store: TabStore) -> [String] { store.tabs.map { $0.webView.url?.lastPathComponent ?? "" } }

    func testBackgroundTabsKeepTheirOrder() {
        let store = TabStore(initialURL: url("start"), isPrivate: true)
        for name in ["1", "2", "3"] { store.newTab(url: url(name), select: false) }
        XCTAssertEqual(names(store), ["start", "1", "2", "3"])
        store.newTab(url: url("next"))
        XCTAssertEqual(names(store), ["start", "next", "1", "2", "3"])
    }

    func testClosingSelectsTheNeighbour() {
        let store = TabStore(initialURL: url("a"), isPrivate: true)
        store.newTab(url: url("b"))
        XCTAssertTrue(store.close(store.tabs[1]))
        XCTAssertEqual(store.selectedIndex, 0)
        XCTAssertFalse(store.close(store.tabs[0]), "The last tab is closed by its window")
        store.reopenLastClosed()
        XCTAssertEqual(names(store), ["a", "b"])
    }

    func testClosingAWindowRemembersEveryTabInOrder() {
        let store = TabStore(initialURL: url("a"), isPrivate: true)
        store.newTab(url: url("b"))
        store.closeAll()
        XCTAssertEqual(store.closedTabs.items.map(\.url), [url("a"), url("b")])
    }

    func testPageClosingTheOnlyTabClosesTheWindow() {
        let store = TabStore(initialURL: url("a"), isPrivate: true)
        var closed = 0
        store.onCloseLastTab = { closed += 1 }
        store.tabs[0].webViewDidClose(store.tabs[0].webView)
        XCTAssertEqual(closed, 1)
    }

    func testClosedTabIsFreedWhileAPageWaitsForPermission() async throws {
        let server = try await TestServer(pages: ["/a": .init(body: "<title>Alpha</title>")])
        let store = TabStore(isPrivate: true)
        weak var tab: BrowserTab?
        weak var webView: WKWebView?
        do {
            let opened = store.newTab(url: server.url("/a"))
            (tab, webView) = (opened, opened.webView)
            await wait("the page") { opened.committedURL != nil && !opened.isLoading }
            _ = try await opened.webView.evaluateJavaScript(
                "webkit.messageHandlers.capriNotifications.postMessage({ action: 'request' }); 1"
            )
            await wait("the prompt") { !opened.permissionRequests.isEmpty }
            store.close(opened)
        }
        await wait("the tab to be freed") { tab == nil && webView == nil }
    }

    func testClosedWindowIsFreed() async {
        weak var store: TabStore?
        weak var controller: WKUserContentController?
        do {
            let opened = TabStore(initialURL: url("a"), isPrivate: true)
            (store, controller) = (opened, opened.tabs[0].webView.configuration.userContentController)
            opened.closeAll()
        }
        await wait("the window's objects to be freed") { store == nil && controller == nil }
    }
}
