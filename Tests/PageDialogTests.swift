import WebKit
import XCTest

@MainActor
final class PageDialogTests: CapriTestCase {

    private func openPage() async throws -> (BrowserTab, TestServer) {
        let server = try await TestServer(pages: ["/a": .init(body: "<title>Alpha</title>"), "/b": .init(body: "<title>Beta</title>")])
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = BrowserTab(configuration: configuration, isPrivate: true)
        tab.load(server.url("/a"))
        await wait("the page") { tab.title == "Alpha" && !tab.isLoading }
        return (tab, server)
    }

    /// Runs script that ends by putting its result in the title, without waiting for it here.
    private func run(_ script: String, in tab: BrowserTab) {
        tab.webView.evaluateJavaScript("setTimeout(() => { \(script) }); 1", completionHandler: nil)
    }

    func testAnswersReachThePage() async throws {
        let (tab, server) = try await openPage()
        run("alert('Hi'); const c = confirm('Sure?'); const p = prompt('Name?', 'Ann'); const q = prompt('Again?'); document.title = [c, p, q].join()", in: tab)

        await wait("the alert") { tab.dialogs.first?.message == "Hi" }
        XCTAssertEqual(tab.dialogs[0].host, "localhost")
        XCTAssertFalse(tab.dialogs[0].isRepeated)
        tab.answer(tab.dialogs[0], accepted: true, text: "", stopMore: false)

        await wait("the confirm") { tab.dialogs.first?.kind == .confirm }
        XCTAssertTrue(tab.dialogs[0].isRepeated)
        tab.answer(tab.dialogs[0], accepted: true, text: "", stopMore: false)

        await wait("the prompt") { tab.dialogs.first?.kind == .prompt(defaultText: "Ann") }
        tab.answer(tab.dialogs[0], accepted: true, text: "Bo", stopMore: false)
        await wait("the last prompt") { tab.dialogs.first?.message == "Again?" }
        tab.answer(tab.dialogs[0], accepted: false, text: "ignored", stopMore: false)

        await wait("the result") { tab.title == "true,Bo," }
        _ = server
    }

    func testStoppingDialogsLastsUntilTheNextPage() async throws {
        let (tab, server) = try await openPage()
        run("for (let i = 0; i < 50; i++) alert(i); document.title = 'free'", in: tab)
        await wait("the first") { !tab.dialogs.isEmpty }
        tab.answer(tab.dialogs[0], accepted: true, text: "", stopMore: true)
        await wait("the page to go on") { tab.title == "free" }
        XCTAssertTrue(tab.dialogs.isEmpty)

        tab.load(server.url("/b"))
        await wait("the next page") { tab.title == "Beta" && !tab.isLoading }
        run("alert('new')", in: tab)
        await wait("its dialog") { tab.dialogs.first?.isRepeated == false }
        tab.close()
        XCTAssertTrue(tab.dialogs.isEmpty)
    }

    func testLeavingAPageAnswersItsDialog() async throws {
        let (tab, server) = try await openPage()
        run("alert('stuck')", in: tab)
        await wait("the dialog") { !tab.dialogs.isEmpty }
        tab.load(server.url("/b"))
        await wait("the next page") { tab.title == "Beta" }
    }
}
