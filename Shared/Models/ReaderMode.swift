import Foundation
import WebKit

/// How Reader Mode looks, for every article.
struct ReaderStyle: Codable, Equatable, Sendable {
    enum Theme: String, Codable, CaseIterable, Identifiable, Sendable {
        /// Light or dark, like the rest of Capri.
        case auto, light, sepia, dark
        var id: String { rawValue }
        var title: String {
            switch self {
            case .auto: "Automatic"
            case .light: "Light"
            case .sepia: "Sepia"
            case .dark: "Dark"
            }
        }
    }

    enum Typeface: String, Codable, CaseIterable, Identifiable, Sendable {
        case serif, sans
        var id: String { rawValue }
        var title: String { self == .serif ? "Serif" : "Sans Serif" }
    }

    static let sizes: [Double] = [15, 17, 19, 21, 24, 28]

    var theme: Theme = .auto
    var typeface: Typeface = .serif
    var size = 19.0

    mutating func makeLarger() { size = Self.sizes.first { $0 > size } ?? size }
    mutating func makeSmaller() { size = Self.sizes.last { $0 < size } ?? size }
}

/// An article taken from a page. `html` only has the tags and attributes the script allows.
struct ReaderArticle: Equatable {
    let title: String
    let byline: String
    let site: String
    let html: String
    let language: String
    let isRightToLeft: Bool

    init?(_ result: Any?) {
        guard let values = result as? [String: Any], let html = values["html"] as? String, !html.isEmpty else { return nil }
        self.html = html
        title = values["title"] as? String ?? ""
        byline = values["byline"] as? String ?? ""
        site = values["site"] as? String ?? ""
        language = values["language"] as? String ?? ""
        isRightToLeft = values["direction"] as? String == "rtl"
    }

    /// The page Reader Mode shows. Its policy allows pictures and Capri's own style, nothing else.
    func page(style: ReaderStyle, css: String) -> String {
        let details = [byline, site].filter { !$0.isEmpty }.map(Self.escaped).joined(separator: " · ")
        return """
        <!DOCTYPE html>
        <html lang="\(Self.escaped(language))" dir="\(isRightToLeft ? "rtl" : "ltr")" \
        data-theme="\(style.theme.rawValue)" data-typeface="\(style.typeface.rawValue)" style="font-size: \(style.size)px">
        <head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src http: https: data:; style-src 'unsafe-inline'">
        <meta name="viewport" content="width=device-width">
        <title>\(Self.escaped(title))</title><style>\(css)</style></head>
        <body><header><p>\(details)</p><h1>\(Self.escaped(title))</h1></header>
        <article>\(html)</article></body></html>
        """
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// Reader Mode for one tab: finds the article, and shows it in a web view of its own that can't
/// run scripts.
@MainActor
final class ReaderMode: NSObject, ObservableObject {

    /// Whether the page on screen looks like an article.
    @Published private(set) var isAvailable = false
    /// The view with the article, while Reader Mode is on.
    @Published private(set) var webView: WKWebView?

    var isActive: Bool { webView != nil }

    /// Called with a link the user clicked in the article.
    var onOpen: (@MainActor (_ url: URL, _ inNewTab: Bool) -> Void)?

    /// The page's tracker and ad lists, which also apply to the pictures in the article.
    var ruleLists: [WKContentRuleList] = []

    private weak var page: WKWebView?
    /// The article while it loads, so the page stays on screen until there is something to show.
    private(set) var loading: WKWebView?
    /// Whoever waits to hear whether the article appeared.
    private var opening: CheckedContinuation<Bool, Never>?
    /// Goes up when the page changes, so an answer about an earlier page is ignored.
    private var generation = 0

    /// The least text an article needs before Reader Mode offers itself, and when asked for.
    private static let offeredLength = 1_200, askedLength = 300

    init(page: WKWebView) {
        self.page = page
    }

    /// Looks whether a page that just loaded has an article.
    func check() async {
        let current = generation
        let found = await run(minimumLength: Self.offeredLength, onlyChecks: true) as? Bool == true
        if current == generation, isAvailable != found { isAvailable = found }
    }

    /// Starts over for a new page.
    func reset() {
        generation += 1
        isAvailable = false
        close()
    }

    /// Shows the page's article. Returns false when there is none, or it couldn't be shown.
    func open(style: ReaderStyle) async -> Bool {
        guard let page, webView == nil, loading == nil else { return true }
        let current = generation
        guard let article = await article(minimumLength: Self.askedLength), current == generation else { return false }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = page.configuration.websiteDataStore
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        ruleLists.forEach(configuration.userContentController.add)
        let view = WKWebView(frame: page.bounds, configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.underPageBackgroundColor = .clear
        #if os(macOS)
        view.allowsMagnification = true
        #endif
        view.loadHTMLString(article.page(style: style, css: Self.resource("Reader", "css")), baseURL: page.url)
        loading = view
        return await withCheckedContinuation { opening = $0 }
    }

    private func finishOpening(_ isShown: Bool) {
        opening?.resume(returning: isShown)
        opening = nil
    }

    func close() {
        loading = nil
        // Closed on purpose, or the page changed, so nothing went wrong.
        finishOpening(true)
        if webView != nil { webView = nil }
    }

    /// Restyles the article on screen, keeping the reader's place.
    func apply(_ style: ReaderStyle) {
        // Capri's own script still runs where the page's can't.
        webView?.evaluateJavaScript("""
        (() => {
          const root = document.documentElement, place = scrollY / Math.max(root.scrollHeight, 1);
          root.dataset.theme = "\(style.theme.rawValue)";
          root.dataset.typeface = "\(style.typeface.rawValue)";
          root.style.fontSize = "\(style.size)px";
          scrollTo(0, place * root.scrollHeight);
        })()
        """, completionHandler: nil)
    }

    func article(minimumLength: Int) async -> ReaderArticle? {
        ReaderArticle(await run(minimumLength: minimumLength, onlyChecks: false))
    }

    private func run(minimumLength: Int, onlyChecks: Bool) async -> Any? {
        guard let page else { return nil }
        let script = "return (\(Self.resource("ReaderArticle", "js")))(minimumLength, onlyChecks)"
        return try? await page.callAsyncJavaScript(
            script, arguments: ["minimumLength": minimumLength, "onlyChecks": onlyChecks],
            in: nil, contentWorld: ClickedElement.world
        )
    }

    private static func resource(_ name: String, _ type: String) -> String {
        guard let url = Bundle(for: ReaderMode.self).url(forResource: name, withExtension: type),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("\(name).\(type) is missing from the app")
            return ""
        }
        return text
    }
}

extension ReaderMode: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === loading else { return }
        loading = nil
        self.webView = webView
        finishOpening(true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(webView) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(webView) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        failed(webView)
        // The page itself is still there under an article that is gone.
        if webView === self.webView { close() }
    }

    private func failed(_ webView: WKWebView) {
        guard webView === loading else { return }
        loading = nil
        finishOpening(false)
    }

    /// "Open Link in New Window" in the article's context menu.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { onOpen?(url, true) }
        return nil
    }

    /// The article stays put; its links open in the tab.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard action.navigationType == .linkActivated, let url = action.request.url else {
            return decisionHandler(action.navigationType == .other ? .allow : .cancel)
        }
        decisionHandler(.cancel)
        #if os(macOS)
        onOpen?(url, action.modifierFlags.contains(.command))
        #else
        onOpen?(url, false)
        #endif
    }
}
