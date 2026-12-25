import WebKit
import XCTest

@MainActor
final class BrowserTabTests: CapriTestCase {

    private func page(_ title: String, _ body: String = "") -> TestServer.Page {
        TestServer.Page(body: "<html><head><title>\(title)</title></head><body>\(body)</body></html>")
    }

    private func makeTab(isPrivate: Bool = false) -> BrowserTab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        return BrowserTab(configuration: configuration, isPrivate: isPrivate)
    }

    private func open(_ url: URL, in tab: BrowserTab) async {
        tab.load(url)
        await wait("\(url.path) to load") { tab.committedURL == url && !tab.isLoading }
    }

    // MARK: History

    func testTitleOfALoadingPageStaysOutOfThePreviousVisit() async throws {
        let server = try await TestServer(pages: [
            "/a": page("Alpha"), "/b": page("Beta", "<img src=/slow>"), "/slow": .init(body: "", delay: 0.5),
        ])
        let tab = makeTab()
        await open(server.url("/a"), in: tab)
        tab.load(server.url("/b"))
        await wait("the second title") { tab.title == "Beta" }
        XCTAssertEqual(HistoryStore.shared.entries.map(\.title), ["Alpha"])
        await wait("the second visit") { HistoryStore.shared.entries.map(\.title) == ["Beta", "Alpha"] }
    }

    func testInPageNavigationIsRecorded() async throws {
        let server = try await TestServer(pages: ["/a": page("Alpha")])
        let tab = makeTab()
        await open(server.url("/a"), in: tab)
        await wait("the visit") { !HistoryStore.shared.entries.isEmpty }

        _ = try await tab.webView.evaluateJavaScript("history.replaceState({}, '', '/a?tidy'); location.hash = 'part'; 1")
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(HistoryStore.shared.entries.map(\.title), ["Alpha"], "Address edits aren't visits")

        _ = try await tab.webView.evaluateJavaScript("history.pushState({}, '', '/next'); document.title = 'Next'; 1")
        await wait("the in-page visit") { HistoryStore.shared.entries.map(\.title) == ["Next", "Alpha"] }
        XCTAssertEqual(HistoryStore.shared.entries.first?.url, server.url("/next"))
    }

    func testPrivateTabsKeepNoHistory() async throws {
        let server = try await TestServer(pages: ["/a": page("Alpha")])
        let tab = makeTab(isPrivate: true)
        await open(server.url("/a"), in: tab)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(HistoryStore.shared.entries.isEmpty)
        XCTAssertTrue(FaviconStore.shared.icons.isEmpty)
    }

    // MARK: Errors

    func testGoBackFromAnErrorReturnsToThePageBeforeIt() async throws {
        let server = try await TestServer(pages: ["/a": page("Alpha"), "/b": page("Beta")])
        let tab = makeTab()
        await open(server.url("/a"), in: tab)
        await open(server.url("/b"), in: tab)
        tab.load(URL(string: "http://localhost:1/")!)
        await wait("the error") { tab.loadError != nil }
        XCTAssertTrue(tab.canGoBackOverall)

        tab.goBack()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(tab.loadError)
        XCTAssertEqual(tab.url, server.url("/b"))
        tab.goBack()
        await wait("the first page") { tab.url == server.url("/a") }
    }

    func testInsecurePageIsOnlyOfferedWhenTheSiteFailed() {
        let http = URL(string: "http://example.com/")!
        func error(_ code: Int) -> LoadError {
            LoadError(error: NSError(domain: NSURLErrorDomain, code: code), url: http, upgradedFrom: http)
        }
        XCTAssertEqual(error(NSURLErrorSecureConnectionFailed).insecureURL, http)
        XCTAssertEqual(error(NSURLErrorCannotConnectToHost).insecureURL, http)
        XCTAssertNil(error(NSURLErrorNotConnectedToInternet).insecureURL)
        XCTAssertNil(error(NSURLErrorCannotFindHost).insecureURL)
    }

    // MARK: Links for other apps

    func testEmailLinksLeaveThePageAlone() async throws {
        let server = try await TestServer(pages: ["/a": page("Alpha", "<a id=m href='mailto:x@example.com'>Email</a>")])
        let tab = makeTab()
        var opened: [URL] = []
        tab.onOpenExternalURL = { url, _, _ in opened.append(url) }
        await open(server.url("/a"), in: tab)
        _ = try await tab.webView.evaluateJavaScript("document.getElementById('m').click(); 1")
        await wait("the link") { opened.map(\.absoluteString) == ["mailto:x@example.com"] }
        XCTAssertNil(tab.loadError)
        XCTAssertEqual(tab.url, server.url("/a"))
    }
}
