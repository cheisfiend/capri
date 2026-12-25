import WebKit
import XCTest

@MainActor
final class FindInPageTests: CapriTestCase {

    func testFinding() async throws {
        let server = try await TestServer(pages: [
            "/a": .init(body: "<title>Alpha</title><p id=1>apple pie</p><p id=2>Apple tart</p><p id=3>applause</p>"),
        ])
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = BrowserTab(configuration: configuration, isPrivate: true)
        tab.load(server.url("/a"))
        await wait("the page") { tab.title == "Alpha" && !tab.isLoading }

        func match() async throws -> String {
            try await tab.webView.evaluateJavaScript(
                "getSelection().anchorNode.parentElement.id + ':' + getSelection()") as? String ?? ""
        }
        func type(_ text: String) async {
            tab.find.query = text
            await tab.find.queryChanged()
        }
        tab.find.open()
        XCTAssertTrue(tab.find.isActive)

        await type("app")
        var found = try await match()
        XCTAssertEqual(found, "1:app")
        await type("apple")
        found = try await match()
        XCTAssertEqual(found, "1:apple", "Typing more stays on the same match")
        await tab.find.next()
        found = try await match()
        XCTAssertEqual(found, "2:Apple")
        await tab.find.next()
        found = try await match()
        XCTAssertEqual(found, "1:apple", "Wraps around")
        await tab.find.previous()
        found = try await match()
        XCTAssertEqual(found, "2:Apple")

        XCTAssertFalse(tab.find.hasNoMatch)
        await type("zebra")
        XCTAssertTrue(tab.find.hasNoMatch)
        await type("")
        XCTAssertFalse(tab.find.hasNoMatch)

        tab.load(server.url("/a"))
        await wait("the bar to close with the page") { !tab.find.isActive }
    }
}
