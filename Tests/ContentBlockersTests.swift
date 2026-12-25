import WebKit
import XCTest

@MainActor
final class ContentBlockersTests: CapriTestCase {

    private func isBlocked(_ url: String, by rules: [[String: Any]]) throws -> Bool {
        try rules.contains { rule in
            guard (rule["action"] as? [String: String])?["type"] == "block",
                  let pattern = (rule["trigger"] as? [String: Any])?["url-filter"] as? String else { return false }
            return try NSRegularExpression(pattern: pattern)
                .firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
        }
    }

    func testRulesMatchDomainsAndSubdomainsOnly() throws {
        let trackers = ContentBlockers.trackerRules, ads = ContentBlockers.adRules
        XCTAssertTrue(try isBlocked("https://www.google-analytics.com/ga.js", by: trackers))
        XCTAssertTrue(try isBlocked("https://google-analytics.com:443/ga.js", by: trackers))
        XCTAssertTrue(try isBlocked("https://ad.doubleclick.net/x", by: ads))
        XCTAssertFalse(try isBlocked("https://notdoubleclick.net/x", by: ads))
        XCTAssertFalse(try isBlocked("https://doubleclick.net.example.com/x", by: ads))
        XCTAssertFalse(try isBlocked("https://example.com/?u=https://doubleclick.net/", by: ads))
    }

    func testListsHaveNoDuplicatesAndOnlyBlockThirdParties() {
        let domains = ContentBlockers.trackerDomains + ContentBlockers.adDomains
        XCTAssertEqual(Set(domains).count, domains.count)
        for rule in ContentBlockers.trackerRules {
            XCTAssertEqual((rule["trigger"] as? [String: Any])?["load-type"] as? [String], ["third-party"])
        }
    }

    func testListsCompileWithExceptions() async {
        var settings = BrowserSettings()
        settings.setBlocksContent(false, on: "www.example.com")
        XCTAssertFalse(settings.blocksContent(on: "example.com"))
        let both = await ContentBlockers().ruleLists(for: settings)
        XCTAssertEqual(both.count, 2)
        settings.blockAds = false
        let trackers = await ContentBlockers().ruleLists(for: settings)
        XCTAssertEqual(trackers.count, 1)
        settings.blockTrackers = false
        let none = await ContentBlockers().ruleLists(for: settings)
        XCTAssertTrue(none.isEmpty)
        XCTAssertFalse(settings.blocksContent(on: "other.com"))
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
