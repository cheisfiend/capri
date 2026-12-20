import Foundation
import WebKit

/// One open tab: a `WKWebView` plus the published state the interface draws from.
///
/// Uses only WebKit and Foundation so it can be shared with a future iOS app.
@MainActor
final class BrowserTab: NSObject, ObservableObject, Identifiable {

    let id = UUID()
    let webView: WKWebView
    /// Private tabs keep no history and use a data store that is thrown away.
    let isPrivate: Bool

    @Published private(set) var title: String = ""
    @Published private(set) var url: URL?
    @Published private(set) var faviconURL: URL?
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false
    @Published private(set) var estimatedProgress: Double = 0
    /// A page Capri draws itself (History, Bookmarks) showing in place of the web view.
    @Published private(set) var internalPage: InternalPage?

    /// The history entry for the page on screen, so a title that arrives late can be saved.
    private var currentVisitID: HistoryEntry.ID?

    /// Asked to create a tab for a page that opens a new window (`target="_blank"`, `window.open`).
    /// Must return the new tab's web view, built from the given configuration.
    var onRequestNewTab: (@MainActor (WKWebViewConfiguration, WKNavigationAction) -> WKWebView?)?

    /// Called when the page closes itself with `window.close()`.
    var onRequestClose: (@MainActor () -> Void)?

    private var observations: [NSKeyValueObservation] = []

    /// A tab with no page loaded yet shows the start page.
    var isBlank: Bool { url == nil && !isLoading && internalPage == nil }

    /// The title to show in the tab list.
    var displayTitle: String {
        if let internalPage { return internalPage.title }
        if !title.isEmpty { return title }
        if let url { return AddressResolver.displayString(for: url) }
        return "New Tab"
    }

    init(configuration: WKWebViewConfiguration, url: URL? = nil, isPrivate: Bool = false) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        self.isPrivate = isPrivate
        super.init()

        webView.allowsBackForwardNavigationGestures = true
        #if os(macOS)
        webView.allowsMagnification = true
        #endif
        webView.navigationDelegate = self
        webView.uiDelegate = self
        apply(SettingsStore.shared.values)

        observeWebView()

        if let url {
            load(url)
        }
    }

    // MARK: - Navigation

    func load(_ url: URL) {
        internalPage = nil
        webView.load(URLRequest(url: url))
    }

    /// Loads whatever the user typed: a URL, a host name, a Capri page or a search.
    func load(userInput: String) {
        if let page = InternalPage(address: userInput) {
            open(page)
            return
        }
        guard let url = AddressResolver.url(for: userInput) else { return }
        load(url)
    }

    /// Shows one of Capri's own pages in this tab. Back returns to the web page underneath.
    func open(_ page: InternalPage) {
        webView.stopLoading()
        internalPage = page
    }

    /// Back works while a Capri page shows over a web page, as well as through web history.
    var canGoBackOverall: Bool { internalPage != nil ? url != nil : canGoBack }

    func goBack() {
        if internalPage != nil {
            internalPage = nil
        } else {
            webView.goBack()
        }
    }

    func goForward() {
        internalPage = nil
        webView.goForward()
    }

    func reload() {
        if isLoading {
            webView.stopLoading()
        } else {
            webView.reload()
        }
    }

    /// Applies the settings that live on the web view itself. Per-page settings
    /// (JavaScript, HTTPS, privacy signals) are applied to each navigation instead.
    func apply(_ settings: BrowserSettings) {
        #if DEBUG
        webView.isInspectable = true
        #else
        webView.isInspectable = settings.webInspectorEnabled
        #endif
    }

    // MARK: - Private

    private func observeWebView() {
        observations = [
            webView.observe(\.title, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.title = webView.title ?? ""
                    if let id = self.currentVisitID {
                        HistoryStore.shared.updateTitle(self.title, for: id)
                    }
                }
            },
            webView.observe(\.url, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.url?.host != webView.url?.host { self.faviconURL = nil }
                    self.url = webView.url
                }
            },
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.canGoBack = webView.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.canGoForward = webView.canGoForward }
            },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.isLoading = webView.isLoading }
            },
            webView.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.estimatedProgress = webView.estimatedProgress }
            },
        ]
    }

    /// Asks the page for its icon, falling back to `/favicon.ico`.
    private func refreshFavicon() {
        let script = """
        (() => {
          const link = document.querySelector("link[rel~='icon'], link[rel='apple-touch-icon']");
          return link ? link.href : null;
        })()
        """
        webView.evaluateJavaScript(script) { [weak self] result, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let href = result as? String, let icon = URL(string: href) {
                    self.faviconURL = icon
                } else if let url = self.url, let host = url.host, let scheme = url.scheme,
                          scheme == "http" || scheme == "https" {
                    self.faviconURL = URL(string: "\(scheme)://\(host)/favicon.ico")
                }
                // Keep a copy for history and bookmarks, except in private windows.
                if !self.isPrivate, let icon = self.faviconURL, let page = self.url {
                    FaviconStore.shared.fetchIcon(at: icon, forPageAt: page)
                }
            }
        }
    }
}

// MARK: - WKNavigationDelegate

extension BrowserTab: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        let settings = SettingsStore.shared.values
        preferences.allowsContentJavaScript = settings.javaScriptEnabled
        decisionHandler(.allow, preferences)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        refreshFavicon()
        recordVisit()
    }

    private func recordVisit() {
        guard !isPrivate, let url, url.scheme == "http" || url.scheme == "https" else {
            currentVisitID = nil
            return
        }
        currentVisitID = HistoryStore.shared.recordVisit(url: url, title: title)
    }
}

// MARK: - WKUIDelegate

extension BrowserTab: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        onRequestNewTab?(configuration, navigationAction)
    }

    func webViewDidClose(_ webView: WKWebView) {
        onRequestClose?()
    }
}
