import WebKit
import XCTest

/// Site icons, page source, context menu details and sound.
@MainActor
final class PageToolsTests: CapriTestCase {
    private let page = URL(string: "https://example.com/deep/page")!
    private func url(_ path: String) -> URL { URL(string: "https://example.com/\(path)")! }

    func testTheBestIconComesFirst() {
        let icons = SiteIcon.candidates(from: [
            ["href": "https://example.com/16.png", "sizes": "16x16", "type": "", "rel": "icon"],
            ["href": "https://example.com/512.png", "sizes": "512x512", "type": "", "rel": "icon"],
            ["href": "https://example.com/48.png", "sizes": "32x32 48x48", "type": "", "rel": "icon"],
            ["href": "https://example.com/touch.png", "sizes": "", "type": "", "rel": "apple-touch-icon"],
        ])
        XCTAssertEqual(SiteIcon.ranked(icons, page: page), [url("48.png"), url("512.png"), url("16.png"), url("favicon.ico")])
        let vector = SiteIcon.Candidate(url: url("icon.svg"), isVector: true)
        XCTAssertEqual(SiteIcon.ranked(icons + [vector], page: page).first, url("icon.svg"))
        XCTAssertEqual(SiteIcon.ranked([], page: page), [url("favicon.ico")])
    }

    func testWebPagesAreNotIcons() {
        XCTAssertFalse(SiteIcon.isImage(Data("<!doctype html><html><body><svg></svg></body></html>".utf8)))
        XCTAssertFalse(SiteIcon.isImage(Data()))
        XCTAssertTrue(SiteIcon.isImage(Data(#"<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg"/>"#.utf8)))
        let gif = Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")!
        XCTAssertTrue(SiteIcon.isImage(gif))
    }

    func testSourceIsWhatTheServerSent() async throws {
        let html = "<!DOCTYPE html>\n<TITLE>Raw</TITLE><p>one<script>document.body.append('two')</script>"
        let server = try await TestServer(pages: ["/a": .init(body: html)])
        let tab = BrowserTab(configuration: WKWebViewConfiguration(), url: server.url("/a"), isPrivate: true)
        await wait("the page") { tab.title == "Raw" && !tab.isLoading }
        let source = try await PageSource.load(from: tab.webView)
        XCTAssertEqual(source, html)
        XCTAssertEqual(PageSource.decode(Data([0x63, 0xe9]), encodingName: "iso-8859-1"), "cé")
    }

    func testClickedElementsAreReportedToTheirTab() async throws {
        let html = "<title>Menu</title><a href='/next'><img id=i src='data:image/gif;base64,R0lGODlhAQABAAAAACw='></a>"
        let server = try await TestServer(pages: ["/a": .init(body: html)])
        let store = TabStore(initialURL: server.url("/a"), isPrivate: true)
        await wait("the page") { store.tabs[0].title == "Menu" && !store.tabs[0].isLoading }
        _ = try await store.tabs[0].webView.evaluateJavaScript(
            "document.getElementById('i').dispatchEvent(new MouseEvent('contextmenu', { bubbles: true })); 1")
        await wait("the report") { store.tabs[0].clickedElement.link != nil }
        XCTAssertEqual(store.tabs[0].clickedElement.link, server.url("/next"))
        XCTAssertEqual(store.tabs[0].clickedElement.image?.scheme, "data")
        let seen = try await store.tabs[0].webView.evaluateJavaScript("typeof webkit.messageHandlers.capriContextMenu") as? String
        XCTAssertEqual(seen, "undefined", "Pages can't see the handler")
        store.closeAll()
    }

    func testMutingAndInspectorAreAvailable() {
        let tab = BrowserTab(configuration: WKWebViewConfiguration(), isPrivate: true)
        XCTAssertTrue(tab.canMute, "WebKit no longer offers what muting needs")
        XCTAssertTrue(tab.webView.canToggleInspector, "WebKit no longer offers what the inspector needs")
        tab.toggleMuted()
        XCTAssertTrue(tab.isMuted)
        XCTAssertFalse(tab.isPlayingAudio)
    }
}
