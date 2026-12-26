import WebKit
import XCTest

@MainActor
final class ReaderModeTests: CapriTestCase {
    private static let paragraph = "The harbour wakes slowly, with boats coming in before the sun, and people waiting on the quay for the first catch of the day, talking about the weather, the price of fuel and the season ahead. "
    private static let article = """
    <html lang="en"><head><title>Harbour | The Daily</title>
    <meta property="og:title" content="A Morning at the &lt;Harbour&gt;"><meta name="author" content="Ada Reyes"><meta property="og:site_name" content="The Daily"></head>
    <body><nav><a href="/1">Home</a><a href="/2">World</a><a href="/3">Sport</a></nav>
    <article><h1>A Morning at the &lt;Harbour&gt;</h1>
    \((1...8).map { "<p onclick='evil()' style='color:red'>Part \($0). \(paragraph)</p>" }.joined())
    <h2>What comes next</h2><p>Read <a href="/more" onmouseover="evil()">the next part</a> or <a href="javascript:evil()">this trap</a>, \(paragraph)</p>
    <script>evil()</script><iframe src="/ad"></iframe><div class="share-buttons">Share this story now</div>
    <p style="display:none">Invisible words</p>
    <figure><img src="/boat.jpg" alt="A &quot;boat&quot;" onerror="evil()"><figcaption>The first boat</figcaption></figure>
    </article>
    <div id="cookie-consent">\((1...20).map { _ in "<p>We store cookies, \(paragraph)</p>" }.joined())</div>
    <div style="display:none"><div>\((1...20).map { _ in "<p>Hidden panel, \(paragraph)</p>" }.joined())</div></div><aside>Popular now</aside><footer>Imprint</footer></body></html>
    """

    private func tab(_ body: String) async throws -> (BrowserTab, TestServer, TabStore) {
        let server = try await TestServer(pages: ["/a": .init(body: body), "/more": .init(body: "More")])
        let store = TabStore(isPrivate: true), tab = store.tabs[0]
        tab.load(server.url("/a"))
        await wait("the page") { tab.committedURL != nil && !tab.isLoading }
        return (tab, server, store)
    }

    func testAnArticleIsFoundAndCleaned() async throws {
        let (tab, server, _) = try await tab(Self.article)
        await wait("the offer") { tab.reader.isAvailable }
        let found = await tab.reader.article(minimumLength: 300)
        let article = try XCTUnwrap(found)
        XCTAssertEqual(article.title, "A Morning at the <Harbour>")
        XCTAssertEqual(article.byline, "Ada Reyes")
        XCTAssertEqual(article.site, "The Daily")
        XCTAssertEqual(article.language, "en")
        XCTAssertFalse(article.isRightToLeft)
        for part in ["Part 1.", "Part 8.", "<h2>What comes next</h2>", "<a href=\"\(server.url("/more").absoluteString)\">the next part</a>",
                     "this trap", "alt=\"A &quot;boat&quot;\"", "<figcaption>The first boat</figcaption>"] {
            XCTAssertTrue(article.html.contains(part), "Missing: \(part)")
        }
        for part in ["evil", "javascript:", "<script", "iframe", "style=", "Share this", "Invisible", "Popular", "store cookies", "Hidden panel", "Imprint", "Sport", "<h1"] {
            XCTAssertFalse(article.html.contains(part), "Shouldn't be there: \(part)")
        }
        let page = article.page(style: ReaderStyle(theme: .sepia, typeface: .sans, size: 21), css: "")
        XCTAssertTrue(page.contains("<h1>A Morning at the &lt;Harbour&gt;</h1>"))
        XCTAssertTrue(page.contains("data-theme=\"sepia\" data-typeface=\"sans\" style=\"font-size: 21.0px\""))
    }

    func testOpeningStylingAndClosing() async throws {
        let (tab, server, store) = try await tab(Self.article)
        let opened = await tab.toggleReader()
        XCTAssertTrue(opened)
        await wait("the article") { tab.reader.isActive }
        let view = try XCTUnwrap(tab.reader.webView)
        XCTAssertTrue(tab.visibleWebView === view)
        await wait("the text") { !view.isLoading }
        func read(_ script: String) async -> String? { try? await view.evaluateJavaScript(script) as? String }
        let heading = await read("document.querySelector('h1').textContent")
        XCTAssertEqual(heading, "A Morning at the <Harbour>")

        SettingsStore.shared.values.readerStyle.theme = .dark
        tab.zoomIn()
        XCTAssertEqual(SettingsStore.shared.values.readerStyle.size, 21, "Zooming changes the text size")
        XCTAssertEqual(tab.zoom, 1)
        let style = await read("document.documentElement.dataset.theme + getComputedStyle(document.documentElement).fontSize")
        XCTAssertEqual(style, "dark21px")
        let background = await read("getComputedStyle(document.documentElement).colorScheme")
        XCTAssertEqual(background, "dark")

        // Links open in the tab, and a new page closes Reader Mode.
        _ = try? await view.evaluateJavaScript("document.querySelector('article a').click(); 1")
        await wait("the next page") { tab.committedURL == server.url("/more") }
        XCTAssertFalse(tab.reader.isActive)
        XCTAssertFalse(tab.reader.isAvailable)
        XCTAssertTrue(tab.visibleWebView === tab.webView)
        XCTAssertEqual(store.tabs.count, 1)
    }

    func testAnArticleThatFailsToShowCanBeTriedAgain() async throws {
        let (tab, _, _) = try await tab(Self.article)
        async let opened = tab.toggleReader()
        await wait("the article to load") { tab.reader.loading != nil }
        tab.reader.webViewWebContentProcessDidTerminate(try XCTUnwrap(tab.reader.loading))
        let wasOpened = await opened
        XCTAssertFalse(wasOpened, "So the window says so")
        XCTAssertFalse(tab.reader.isActive)

        let again = await tab.toggleReader()
        XCTAssertTrue(again)
        XCTAssertTrue(tab.reader.isActive)
        tab.reader.webViewWebContentProcessDidTerminate(try XCTUnwrap(tab.reader.webView))
        XCTAssertTrue(tab.visibleWebView === tab.webView)
    }

    func testPagesWithoutAnArticle() async throws {
        let links = (1...60).map { "<li><a href='/\($0)'>A headline about something, somewhere, number \($0)</a></li>" }.joined()
        let (tab, _, _) = try await tab("<title>Front</title><ul>\(links)</ul><p>Short text here, nothing more to read.</p>")
        await tab.reader.check()
        XCTAssertFalse(tab.reader.isAvailable)
        let opened = await tab.toggleReader()
        XCTAssertFalse(opened)
        XCTAssertFalse(tab.reader.isActive)
    }

    func testStyleSizesStopAtTheEnds() {
        var style = ReaderStyle()
        for _ in 0..<20 { style.makeLarger() }
        XCTAssertEqual(style.size, ReaderStyle.sizes.last)
        for _ in 0..<20 { style.makeSmaller() }
        XCTAssertEqual(style.size, ReaderStyle.sizes.first)
    }
}
