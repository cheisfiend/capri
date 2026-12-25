import WebKit
import XCTest

@MainActor
final class ContentBlockersTests: CapriTestCase {

    /// Big enough to pass for a real list next to the ones made here.
    private func text(version: String, _ filters: String) -> String {
        "[Adblock Plus 2.0]\n! Version: \(version)\n\(filters)\n"
    }

    private func write(_ texts: [FilterListSource: String]) throws -> URL {
        let builtIn = folder.appendingPathComponent("app", isDirectory: true)
        try FileManager.default.createDirectory(at: builtIn, withIntermediateDirectories: true)
        for (source, text) in texts {
            try Data(text.utf8).write(to: builtIn.appendingPathComponent("\(source.rawValue).txt"))
        }
        return builtIn
    }

    private func blockers(_ texts: [FilterListSource: String], fetch: @escaping FilterListFiles.Fetch = { _ in throw FilterListError.download }) throws -> ContentBlockers {
        ContentBlockers(files: FilterListFiles(builtIn: try write(texts), folder: folder.appendingPathComponent("lists"), fetch: fetch),
                        store: WKContentRuleListStore(url: folder))
    }

    private var small: [FilterListSource: String] {
        [.easyList: text(version: "202601010000", "/ad.js\n/both.js\n##.ad\n@@/ad.js?allowed"),
         .easyPrivacy: text(version: "202601020000", "/track.js\n/both.js")]
    }

    func testBuiltInListsCompile() async throws {
        // The real lists, as they come with the app.
        let blockers = ContentBlockers(files: FilterListFiles(folder: folder.appendingPathComponent("lists")),
                                       store: WKContentRuleListStore(url: folder))
        await blockers.prepared()
        let lists = await blockers.ruleLists(for: BrowserSettings())
        XCTAssertGreaterThanOrEqual(lists.count, 5, "Both lists need several rule lists")
        XCTAssertFalse(lists.contains { $0.identifier.contains("starter") })
        let date = try XCTUnwrap(blockers.listDate)
        XCTAssertGreaterThan(date, Date(timeIntervalSince1970: 1_766_000_000))
    }

    func testSettingsChooseTheLists() async throws {
        let blockers = try blockers(small)
        let first = await blockers.ruleLists(for: BrowserSettings())
        XCTAssertTrue(first.allSatisfy { $0.identifier.contains("starter") }, "The first page doesn't wait for the full lists")
        XCTAssertEqual(first.count, 2)
        await blockers.prepared()
        XCTAssertEqual(blockers.revision, 1)

        var settings = BrowserSettings()
        settings.blockAds = false
        let trackers = await blockers.ruleLists(for: settings)
        XCTAssertEqual(trackers.map { ContentBlockers.kind(ofList: $0.identifier) }, [.trackers])
        settings.blockTrackers = false
        let none = await blockers.ruleLists(for: settings)
        XCTAssertTrue(none.isEmpty)

        // The next launch finds the compiled copies.
        let next = try self.blockers(small)
        let lists = await next.ruleLists(for: BrowserSettings())
        XCTAssertEqual(lists.count, 3)
        XCTAssertFalse(lists.contains { $0.identifier.contains("starter") })
    }

    func testUpdatesReplaceTheLists() async throws {
        let new = text(version: "202602010000", "/newer.js\n/padding-so-the-file-is-long-enough.js")
        let blockers = try blockers(small) { _ in Data(new.utf8) }
        await blockers.update()
        XCTAssertEqual(blockers.updateState, .idle)
        XCTAssertEqual(blockers.listDate, FilterListFiles.Key([.easyList: new, .easyPrivacy: new]).date)
        let next = try self.blockers(small)
        XCTAssertEqual(next.listDate, blockers.listDate, "The next launch uses the download")
        _ = try write([.easyList: text(version: "202603010000", "/a.js"), .easyPrivacy: text(version: "202603010000", "/a.js")])
        let upgraded = ContentBlockers(files: FilterListFiles(builtIn: folder.appendingPathComponent("app"), folder: folder.appendingPathComponent("lists")),
                                       store: nil)
        XCTAssertGreaterThan(try XCTUnwrap(upgraded.listDate), try XCTUnwrap(blockers.listDate), "Until the app brings newer ones")
    }

    func testFailedUpdatesKeepTheLists() async throws {
        let answers: [Data?] = [nil, Data("<html>Sign in to this network</html>".utf8), Data("[Adblock Plus 2.0]\n".utf8),
                                Data(text(version: "202602010000", String(repeating: "! nothing\n", count: 40)).utf8)]
        for answer in answers {
            let blockers = try blockers(small) { _ in
                guard let answer else { throw FilterListError.download }
                return answer
            }
            let date = blockers.listDate
            await blockers.update()
            XCTAssertEqual(blockers.updateState, .failed)
            XCTAssertEqual(blockers.listDate, date)
            let lists = await blockers.ruleLists(for: BrowserSettings())
            XCTAssertEqual(lists.count, 3)
        }
    }

    func testUpdatesOnlyWhenDueAndAllowed() async throws {
        let fetched = Counter()
        let blockers = try blockers(small) { _ in
            fetched.add()
            throw FilterListError.download
        }
        let published = try XCTUnwrap(blockers.listDate)
        var settings = BrowserSettings()
        await blockers.updateIfDue(settings: settings, now: published.addingTimeInterval(86_400))
        settings.updateBlockLists = false
        await blockers.updateIfDue(settings: settings, now: published.addingTimeInterval(86_400 * 30))
        XCTAssertEqual(fetched.count, 0)
        settings.updateBlockLists = true
        await blockers.updateIfDue(settings: settings, now: published.addingTimeInterval(86_400 * 5))
        XCTAssertEqual(fetched.count, 1)
    }

    func testPausingCoversSubdomains() {
        var settings = BrowserSettings()
        settings.setBlocksContent(false, on: "www.example.com")
        XCTAssertFalse(settings.blocksContent(on: "example.com"))
        XCTAssertFalse(settings.blocksContent(on: "shop.example.com"))
        XCTAssertTrue(settings.blocksContent(on: "notexample.com"))
        settings.setBlocksContent(true, on: "shop.example.com")
        XCTAssertTrue(settings.blockerExceptions.isEmpty)
    }

    func testPagesAreBlockedCountedAndPausedPerSite() async throws {
        let blockers = try blockers(small)
        await blockers.prepared()
        ContentBlockers.shared = blockers
        let html = """
        <title>Page</title><p class=ad id=ad>Ad</p>
        <script src=/ad.js></script><script src=/ad.js?allowed></script>
        <script src=/track.js></script><script src=/both.js></script><script src=/fine.js></script>
        """
        let server = try await TestServer(pages: ["/a": .init(body: html), "/popup": .init(body: "<title>Popup</title><script src=/ad.js></script>")])
        let store = TabStore(initialURL: server.url("/a"), isPrivate: true)
        let tab = store.tabs[0]
        await wait("the page") { tab.title == "Page" && !tab.isLoading }
        XCTAssertEqual(Set(server.requestedPaths).intersection(["/ad.js", "/track.js", "/both.js"]), [])
        XCTAssertTrue(server.requestedPaths.contains("/ad.js?allowed"))
        XCTAssertTrue(server.requestedPaths.contains("/fine.js"))
        await wait("the count") { tab.blocked.total == 3 }
        XCTAssertGreaterThan(tab.blocked.ads, 0)
        XCTAssertGreaterThan(tab.blocked.trackers, 0)
        let display = try await tab.webView.evaluateJavaScript("getComputedStyle(document.getElementById('ad')).display") as? String
        XCTAssertEqual(display, "none")

        // A page opened by a page is blocked too.
        SettingsStore.shared.values.blockPopups = false
        _ = try await tab.webView.evaluateJavaScript("window.open('/popup'); 1")
        await wait("the pop-up") { store.tabs.count == 2 && store.tabs[1].title == "Popup" && !store.tabs[1].isLoading }
        await wait("its count") { store.tabs[1].blocked.ads == 1 }

        SettingsStore.shared.values.setBlocksContent(false, on: "localhost")
        tab.reload()
        await wait("the unblocked page") { server.requestedPaths.contains("/track.js") && !tab.isLoading }
        XCTAssertTrue(server.requestedPaths.contains("/ad.js"))
        XCTAssertEqual(tab.blocked.total, 0)

        SettingsStore.shared.values.setBlocksContent(true, on: "localhost")
        tab.reload()
        await wait("blocking again") { tab.blocked.total == 3 }
        store.closeAll()
    }

    func testSummary() {
        let blocked = BlockedRequests()
        XCTAssertEqual(blocked.summary, "Nothing blocked on this page.")
        let url = URL(string: "https://a.example/1")!
        blocked.add(url, kind: .trackers)
        blocked.add(url, kind: .ads)
        blocked.add(url.appendingPathComponent("2"), kind: .trackers)
        XCTAssertEqual(blocked.summary, "2 trackers blocked on this page.")
        blocked.add(url.appendingPathComponent("3"), kind: .ads)
        XCTAssertEqual(blocked.summary, "2 trackers and 1 ad blocked on this page.")
        blocked.reset()
        XCTAssertEqual(blocked.total, 0)
    }

    func testFirstPageWaitsForItsRules() async throws {
        let server = try await TestServer(pages: ["/a": .init(body: "<title>Alpha</title>")])
        let tab = BrowserTab(configuration: WKWebViewConfiguration(), isPrivate: true)
        var release: CheckedContinuation<Void, Never>?
        tab.whenReady = { await withCheckedContinuation { release = $0 } }
        tab.load(server.url("/a"))
        await wait("the page to ask") { release != nil }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(server.requestedPaths.contains("/a"))
        release?.resume()
        await wait("the page") { tab.title == "Alpha" }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func add() { lock.withLock { value += 1 } }
}
