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
            try await pretendClick(in: opened)
            _ = try await opened.webView.evaluateJavaScript(
                "webkit.messageHandlers.capriNotifications.postMessage({ action: 'request' }); 1"
            )
            await wait("the prompt") { !opened.permissionRequests.isEmpty }
            store.close(opened)
        }
        await wait("the tab to be freed") { tab == nil && webView == nil }
    }

    func testAWorkspaceInTheBackgroundKeepsItsTabsToItself() async throws {
        let server = try await TestServer(pages: ["/a": .init(body: "<title>Alpha</title>"), "/b": .init(body: "<title>Beta</title>")])
        let store = TabStore(initialURL: server.url("/a"))
        let opener = store.tabs[0]
        await wait("the page") { opener.committedURL != nil && !opener.isLoading }
        store.newWorkspace(name: "Work", symbol: "folder")
        let work = store.workspaceID, shown = store.selectedTabID

        let child = opener.webView(opener.webView, createWebViewWith: WKWebViewConfiguration(), for: WKNavigationAction(), windowFeatures: WKWindowFeatures())
        XCTAssertNotNil(child)
        XCTAssertEqual(store.workspaceID, work)
        XCTAssertEqual(store.selectedTabID, shown)
        XCTAssertEqual(store.tabs.count, 1)
        XCTAssertEqual(store.allTabs.count, 3)

        store.closedTabs.removeAll()
        XCTAssertTrue(store.close(opener))
        XCTAssertEqual(store.closedTabs.items.map(\.url), [server.url("/a")])
        store.open(workspace: nil)
        XCTAssertTrue(store.tabs.contains { $0.webView === child })
        store.closeAll()
    }

    func testDownloadsInPrivateWindowsCountAsRunning() async throws {
        let server = try await TestServer(pages: [
            "/file.bin": .init(body: "x", headers: ["Content-Type": "application/octet-stream"], delay: 2),
        ])
        let store = TabStore(isPrivate: true)
        store.tabs[0].download(server.url("/file.bin")) { [folder] _ in folder!.appendingPathComponent("file.bin") }
        await wait("the download to start") { TabStore.runningDownloads == 1 }
        XCTAssertEqual(DownloadManager.shared.runningCount, 0)
        store.closeAll()
        XCTAssertEqual(TabStore.runningDownloads, 0)
    }

    func testNotificationsCarryThePageToOpenAgain() {
        let page = URL(string: "https://example.com/chat")!
        XCTAssertEqual(WebNotifications.page(in: WebNotifications.userInfo(id: "1", page: page)), page)
        XCTAssertNil(WebNotifications.page(in: WebNotifications.userInfo(id: "2", page: nil)), "Private tabs leave no address")
        XCTAssertNil(WebNotifications.page(in: WebNotifications.userInfo(id: "3", page: URL(string: "file:///etc/hosts"))))
    }

    func testPagesCantAskToNotifyWithoutAClick() async throws {
        let server = try await TestServer(pages: ["/a": .init(body: "<title>Alpha</title>")])
        let store = TabStore(initialURL: server.url("/a"), isPrivate: true)
        let tab = store.tabs[0]
        await wait("the page") { tab.committedURL != nil && !tab.isLoading }
        let ask = "return await webkit.messageHandlers.capriNotifications.postMessage({ action: 'request' })"
        let answer = try await tab.webView.callAsyncJavaScript(ask, contentWorld: .page)
        XCTAssertEqual(answer as? String, "default")
        XCTAssertTrue(tab.permissionRequests.isEmpty)
        store.closeAll()
    }

    func testAnswersForThisVisitEndWithItAndYieldToSettings() async throws {
        let server = try await TestServer(pages: ["/a": .init(body: "<title>Alpha</title>"), "/b": .init(body: "<title>Beta</title>")])
        let store = TabStore(initialURL: server.url("/a"))
        let tab = store.tabs[0], origin = try XCTUnwrap(SiteOrigin(server.url("/a")))
        await wait("the page") { tab.committedURL != nil && !tab.isLoading }

        func allow(remember: Bool) async throws {
            try await pretendClick(in: tab)
            _ = try await tab.webView.evaluateJavaScript(
                "webkit.messageHandlers.capriNotifications.postMessage({ action: 'request' }).then((a) => { document.title = a }); 1"
            )
            await wait("the prompt") { !tab.permissionRequests.isEmpty }
            tab.answer(tab.permissionRequests[0], allowed: true, remember: remember)
            await wait("the answer") { tab.title == "granted" }
        }

        try await allow(remember: false)
        XCTAssertTrue(tab.mayNotify(origin))
        tab.load(server.url("/b", host: "127.0.0.1"))
        await wait("the other site") { tab.title == "Beta" }
        XCTAssertFalse(tab.mayNotify(origin), "Another site ends the visit")

        tab.load(server.url("/a"))
        await wait("the page again") { tab.title == "Alpha" && !tab.isLoading }
        try await allow(remember: true)
        XCTAssertTrue(tab.mayNotify(origin))
        SettingsStore.shared.values.setDecision(.deny, for: .notifications, origin: origin)
        XCTAssertFalse(tab.mayNotify(origin), "A saved Deny wins")
        store.closeAll()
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

    func testPageScriptsAreOnlyMadeAgainWhenTheyChange() {
        let store = TabStore(isPrivate: true)
        func scripts() -> [ObjectIdentifier] { store.tabs[0].webView.configuration.userContentController.userScripts.map(ObjectIdentifier.init) }
        let before = scripts()
        SettingsStore.shared.values.appearance = .dark
        SettingsStore.shared.values.setZoom(2, on: "example.com")
        XCTAssertEqual(scripts(), before)
        SettingsStore.shared.values.allowNotifications = false
        XCTAssertNotEqual(scripts(), before)
        store.closeAll()
    }

    func testAWindowCanHaveStoresOfItsOwn() async throws {
        let server = try await TestServer(pages: ["/a": .init(body: "<title>Alpha</title>")])
        var stores = BrowserStores.shared
        stores.settings = SettingsStore(folder: folder)
        stores.history = HistoryStore(folder: folder)
        stores.closedTabs = ClosedTabList()
        stores.settings.values.javaScriptEnabled = false
        let store = TabStore(initialURL: server.url("/a"), stores: stores)
        await wait("the visit") { stores.history.entries.map(\.title) == ["Alpha"] }
        XCTAssertTrue(HistoryStore.shared.entries.isEmpty)
        store.closeAll()
        XCTAssertEqual(stores.closedTabs.items.count, 1)
        XCTAssertTrue(ClosedTabList.shared.items.isEmpty)
    }
}
