import XCTest

@MainActor
final class PageZoomTests: CapriTestCase {

    func testStepsStopAtTheEnds() {
        XCTAssertEqual(PageZoom.level(above: 1), 1.1)
        XCTAssertEqual(PageZoom.level(below: 1), 0.9)
        XCTAssertEqual(PageZoom.level(above: 3), 3)
        XCTAssertEqual(PageZoom.level(below: 0.5), 0.5)
        XCTAssertEqual(PageZoom.level(above: 1.2), 1.25)
        XCTAssertEqual(PageZoom.label(0.67), "67%")
    }

    func testZoomIsSavedPerSite() {
        let store = SettingsStore(folder: folder)
        store.values.setZoom(1.5, on: "www.example.com")
        store.values.setZoom(0.8, on: "other.example")
        store.values.setZoom(1, on: "other.example")
        store.flush()
        let reloaded = SettingsStore(folder: folder).values
        XCTAssertEqual(reloaded.zoom(on: "example.com"), 1.5)
        XCTAssertEqual(reloaded.siteZoom, ["example.com": 1.5], "Sites at their normal size take no room")
        XCTAssertEqual(reloaded.zoom(on: "new.example"), 1)
    }

    func testEveryTabOfASiteFollowsAndPrivateZoomIsNotSaved() async throws {
        let server = try await TestServer(pages: ["/a": .init(body: "<title>A</title>"), "/b": .init(body: "<title>B</title>")])
        for isPrivate in [false, true] {
            SettingsStore.shared.values = BrowserSettings()
            let store = TabStore(initialURL: server.url("/a"), isPrivate: isPrivate)
            let first = store.tabs[0], second = store.newTab(url: server.url("/b"))
            await wait("both pages") { first.canZoom && second.canZoom }
            first.zoomIn()
            first.zoomIn()
            XCTAssertEqual(first.webView.pageZoom, 1.25)
            await wait("the other tab") { second.webView.pageZoom == 1.25 && second.zoom == 1.25 }
            XCTAssertEqual(SettingsStore.shared.values.siteZoom, isPrivate ? [:] : ["localhost": 1.25])
            second.resetZoom()
            await wait("the reset") { first.webView.pageZoom == 1 }
            store.closeAll()
        }
    }
}
