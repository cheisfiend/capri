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
        // The visit counts from when the page connects, not only once its pictures are there.
        XCTAssertTrue(tab.isLoading)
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
        for code in [NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate] {
            XCTAssertNil(error(code).insecureURL, "A wrong certificate is never a reason to go on")
            XCTAssertTrue(error(code).isCertificateProblem)
            XCTAssertEqual(error(code).title, "This Connection Isn't Private")
        }
        XCTAssertNil(error(NSURLErrorNotConnectedToInternet).insecureURL)
        XCTAssertNil(error(NSURLErrorCannotFindHost).insecureURL)
    }

    // MARK: Links for other apps

    func testEmailLinksLeaveThePageAlone() async throws {
        let server = try await TestServer(pages: ["/a": page("Alpha", "<a id=m href='mailto:x@example.com'>Email</a>")])
        let tab = makeTab()
        var opened: [URL] = [], sources: [ExternalLinkSource] = []
        tab.onOpenExternalURL = { opened.append($0); sources.append($1) }
        await open(server.url("/a"), in: tab)
        _ = try await tab.webView.evaluateJavaScript("document.getElementById('m').click(); 1")
        await wait("the link") { opened.map(\.absoluteString) == ["mailto:x@example.com"] }
        XCTAssertNil(tab.loadError)
        XCTAssertEqual(tab.url, server.url("/a"))
        guard case .page(host: "localhost", isClick: _) = sources[0] else { return XCTFail("\(sources)") }
    }

    func testOnlyATypedAddressCountsAsTheUsers() async throws {
        let server = try await TestServer(pages: [
            "/a": page("Alpha"),
            "/redirect": .init(body: "", headers: ["Location": "capri-test://go"], status: "302 Found"),
            "/framed": page("Framed", "<iframe sandbox='allow-scripts allow-top-navigation allow-top-navigation-to-custom-protocols' srcdoc=\"<script>top.location.href='capri-test://frame'</script>\"></iframe>"),
        ])
        let tab = makeTab()
        var asked: [(url: String, source: ExternalLinkSource)] = []
        tab.onOpenExternalURL = { asked.append(($0.absoluteString, $1)) }
        await open(server.url("/a"), in: tab)

        tab.load(URL(string: "mailto:x@example.com")!)
        await wait("the typed address") { asked.count == 1 }
        XCTAssertEqual(asked[0].source, .user)

        tab.load(server.url("/redirect", host: "127.0.0.1"))
        await wait("the redirect") { asked.count == 2 }
        XCTAssertEqual(asked[1].source, .page(host: "127.0.0.1", isClick: false), "Named after the site that sent it on")

        _ = try await tab.webView.evaluateJavaScript("location.href = 'capri-test://script'; 1")
        await wait("the script") { asked.count == 3 }
        XCTAssertEqual(asked[2].source, .page(host: "localhost", isClick: false))

        tab.load(server.url("/framed"))
        await wait("the page with a frame") { tab.title == "Framed" }
        try await Task.sleep(for: .milliseconds(500))
        for link in asked.dropFirst(3) { XCTAssertNotEqual(link.source, .user, "A sandboxed frame has no host of its own") }
    }

    // MARK: The address on show

    func testAPageCantShowAnotherSitesAddressOverItself() async throws {
        let server = try await TestServer(pages: [
            "/evil": page("Evil"), "/bank": .init(body: "<title>Bank</title>", delay: 1.5),
        ])
        let tab = makeTab()
        await open(server.url("/evil"), in: tab)
        let bank = server.url("/bank", host: "127.0.0.1")
        _ = try await tab.webView.evaluateJavaScript("location.href = '\(bank)'; 1")
        await wait("the load to start") { tab.webView.url == bank }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(tab.displayURL, server.url("/evil"))
        XCTAssertEqual(tab.url, server.url("/evil"))
        await wait("the other page") { tab.title == "Bank" }
        XCTAssertEqual(tab.displayURL, bank)
        XCTAssertEqual(tab.committedURL, bank)
    }

    func testAnAddressTheUserAskedForShowsRightAway() async throws {
        let server = try await TestServer(pages: ["/a": page("Alpha"), "/slow": .init(body: "<title>Slow</title>", delay: 1)])
        let tab = makeTab()
        await open(server.url("/a"), in: tab)
        let slow = server.url("/slow", host: "127.0.0.1")
        tab.load(slow)
        XCTAssertEqual(tab.displayURL, slow)
        XCTAssertEqual(tab.committedURL, server.url("/a"))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(tab.displayURL, slow)
        tab.webView.stopLoading()
        await wait("the address of the page on screen") { tab.displayURL == server.url("/a") }
    }

    func testPrivateTabsFollowInPageNavigation() async throws {
        let server = try await TestServer(pages: ["/a": page("Alpha")])
        let tab = makeTab(isPrivate: true)
        await open(server.url("/a"), in: tab)
        _ = try await tab.webView.evaluateJavaScript("history.pushState({}, '', '/next'); 1")
        await wait("the new address") { tab.committedURL == server.url("/next") && tab.url == server.url("/next") }
        XCTAssertTrue(HistoryStore.shared.entries.isEmpty)
    }

    func testReloadingASlowPageLoadsItAgain() async throws {
        let server = try await TestServer(pages: ["/slow": .init(body: "<title>Slow</title>", delay: 0.5)])
        let tab = makeTab()
        tab.load(server.url("/slow"))
        await wait("the first request") { server.requestedPaths.filter { $0 == "/slow" }.count == 1 }
        tab.reload()
        await wait("the second request") { server.requestedPaths.filter { $0 == "/slow" }.count == 2 }
        await wait("the page") { tab.title == "Slow" && !tab.isLoading }
        tab.reloadWithoutCache()
        await wait("the third request") { server.requestedPaths.filter { $0 == "/slow" }.count == 3 }
        tab.reloadOrStop()
        await wait("the load to stop") { !tab.isLoading }
        XCTAssertEqual(tab.url, server.url("/slow"))
    }

    func testAMissingSiteOffersASearchOnlyForTypedText() async throws {
        let tab = makeTab()
        tab.load(userInput: "no-such-site-here.test")
        await wait("the error", timeout: 20) { tab.loadError != nil }
        guard tab.loadError?.code == NSURLErrorCannotFindHost else { throw XCTSkip("Needs a network connection") }
        XCTAssertEqual(tab.loadError?.searchText, "no-such-site-here.test")
        tab.load(URL(string: "https://no-such-site-here.test")!)
        await wait("the error again", timeout: 20) { tab.loadError != nil }
        XCTAssertNil(tab.loadError?.searchText)
    }

    // MARK: Pages that stop

    func testATabKeepsItsPageWhenTheProcessEnds() async throws {
        let server = try await TestServer(pages: ["/a": page("Alpha")])
        let tab = makeTab()
        await open(server.url("/a"), in: tab)
        try endProcess(of: tab)
        await wait("the page to load again") { server.requestedPaths.filter { $0 == "/a" }.count == 2 && !tab.isLoading }
        XCTAssertEqual(tab.url, server.url("/a"))
        XCTAssertFalse(tab.isBlank)
        XCTAssertNotNil(tab.savedTab)
        XCTAssertNil(tab.loadError)

        await wait("the page") { tab.committedURL == server.url("/a") }
        try endProcess(of: tab)
        await wait("the error") { tab.loadError?.title == "This Page Keeps Stopping" }
        XCTAssertEqual(tab.displayURL, server.url("/a"))
    }

    func testATabInTheBackgroundLoadsAgainWhenSelected() async throws {
        let server = try await TestServer(pages: ["/a": page("Alpha"), "/b": page("Beta")])
        let store = TabStore(initialURL: server.url("/a"), isPrivate: true)
        let tab = store.tabs[0]
        await wait("the page") { tab.committedURL != nil && !tab.isLoading }
        store.newTab(url: server.url("/b"))
        try endProcess(of: tab)
        await wait("the tab to go to sleep") { tab.committedURL == nil }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(tab.url, server.url("/a"))
        XCTAssertEqual(server.requestedPaths.filter { $0 == "/a" }.count, 1)
        store.select(tab)
        await wait("the page again") { tab.committedURL == server.url("/a") && !tab.isLoading }
        store.closeAll()
    }

    private func endProcess(of tab: BrowserTab) throws {
        let id = try XCTUnwrap(tab.webView.value(forKey: "_webProcessIdentifier") as? pid_t)
        XCTAssertGreaterThan(id, 0)
        XCTAssertEqual(kill(id, SIGKILL), 0)
    }

    // MARK: Signing in to a server

    func testServersCanAskForANameAndPassword() async throws {
        let server = try await TestServer(pages: ["/attic": .init(body: "<title>Attic</title>", signIn: "ann:secret")])
        let tab = makeTab(isPrivate: true)
        tab.load(server.url("/attic"))
        await wait("the prompt") { !tab.signInRequests.isEmpty }
        let request = tab.signInRequests[0]
        XCTAssertEqual(request.host, server.url("").absoluteString.replacingOccurrences(of: "http://", with: ""))
        XCTAssertEqual(request.realm, "Attic")
        XCTAssertFalse(request.isEncrypted)
        XCTAssertFalse(request.isRetry)
        tab.signIn(request, user: "ann", password: "wrong")
        await wait("the second try") { tab.signInRequests.first?.isRetry == true }
        tab.signIn(tab.signInRequests[0], user: "ann", password: "secret")
        await wait("the page") { tab.title == "Attic" }
        XCTAssertTrue(tab.signInRequests.isEmpty)
    }

    func testDecliningToSignInShowsTheServersAnswer() async throws {
        let server = try await TestServer(pages: ["/attic": .init(body: "<title>Attic</title>", signIn: "ann:secret")])
        let tab = makeTab(isPrivate: true)
        tab.load(server.url("/attic"))
        await wait("the prompt") { !tab.signInRequests.isEmpty }
        tab.declineSignIn(tab.signInRequests[0])
        await wait("the refusal") { tab.title == "Denied" }
    }

    func testPicturesFromElsewhereCantAskForPasswords() async throws {
        let server = try await TestServer(pages: ["/pic": .init(body: "", signIn: "a:b")])
        let other = try await TestServer(pages: ["/a": page("Alpha", "<img src='\(server.url("/pic", host: "127.0.0.1"))'>")])
        let tab = makeTab(isPrivate: true)
        await open(other.url("/a"), in: tab)
        XCTAssertTrue(server.requestedPaths.contains("/pic"))
        XCTAssertTrue(tab.signInRequests.isEmpty)
    }

    // MARK: Icons

    func testIconsOnBlockedSitesAreNotRequested() async throws {
        let icon = "<svg xmlns='http://www.w3.org/2000/svg'/>"
        let icons = try await TestServer(pages: ["/blocked.svg": .init(body: icon, headers: ["Content-Type": "image/svg+xml"])])
        let address = icons.url("/blocked.svg", host: "127.0.0.1")
        let server = try await TestServer(pages: ["/a": page("Alpha", "<link rel=icon href='\(address)'>")])
        let compiled = try await WKContentRuleListStore(url: folder).compileContentRuleList(
            forIdentifier: "test", encodedContentRuleList: #"[{"trigger":{"url-filter":"blocked"},"action":{"type":"block"}}]"#
        )
        let list = try XCTUnwrap(compiled)
        let tab = makeTab(isPrivate: true)
        tab.ruleLists = [list]
        await open(server.url("/a"), in: tab)
        await wait("the icon of the site itself") { server.requestedPaths.contains("/favicon.ico") }
        XCTAssertEqual(icons.requestedPaths, [])
    }

    func testLargeIconsAreRefused() async throws {
        let big = "<svg xmlns='http://www.w3.org/2000/svg'>" + String(repeating: " ", count: SiteIconLoader.sizeLimit) + "</svg>"
        let server = try await TestServer(pages: ["/big": .init(body: big), "/small": .init(body: "<svg xmlns='http://www.w3.org/2000/svg'/>")])
        let large = await SiteIconLoader.data(at: server.url("/big")), small = await SiteIconLoader.data(at: server.url("/small"))
        XCTAssertNil(large)
        XCTAssertNotNil(small)
    }

    // MARK: Blocking

    func testStoppingALoadPutsBackTheListsOfThePageOnScreen() async throws {
        let server = try await TestServer(pages: ["/a": page("Alpha"), "/slow": .init(body: "", delay: 1)])
        let compiled = try await WKContentRuleListStore(url: folder).compileContentRuleList(
            forIdentifier: "test", encodedContentRuleList: #"[{"trigger":{"url-filter":"blocked"},"action":{"type":"block"}}]"#
        )
        let list = try XCTUnwrap(compiled)
        SettingsStore.shared.values.setBlocksContent(false, on: "127.0.0.1")
        let tab = makeTab()
        tab.whenReady = {}
        tab.ruleLists = [list]
        await open(server.url("/a"), in: tab)
        XCTAssertEqual(tab.attachedLists.count, 1)
        tab.load(server.url("/slow", host: "127.0.0.1"))
        await wait("the lists to go") { tab.attachedLists.isEmpty }
        tab.stop()
        await wait("the lists to come back") { tab.attachedLists.count == 1 }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(tab.isLoading)
        XCTAssertEqual(server.requestedPaths.filter { $0 == "/slow" }, [])
        XCTAssertEqual(tab.url, server.url("/a"))

        tab.load(server.url("/slow", host: "127.0.0.1"))
        await wait("the load to be under way") { server.requestedPaths.filter { $0 == "/slow" }.count > 0 }
        XCTAssertTrue(tab.attachedLists.isEmpty)
        tab.stop()
        await wait("the lists to come back again") { tab.attachedLists.count == 1 && !tab.isLoading }
    }
}
