import Foundation
import WebKit

/// One open tab: a `WKWebView` plus the published state the interface draws from.
///
/// Uses only WebKit and Foundation so it can be shared with a future iOS app.
@MainActor
final class BrowserTab: NSObject, ObservableObject, Identifiable {

    let id = UUID()
    let webView: WKWebView

    @Published private(set) var title: String = ""
    @Published private(set) var url: URL?
    @Published private(set) var faviconURL: URL?
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false
    @Published private(set) var estimatedProgress: Double = 0

    /// Asked to create a tab for a page that opens a new window (`target="_blank"`, `window.open`).
    /// Must return the new tab's web view, built from the given configuration.
    var onRequestNewTab: (@MainActor (WKWebViewConfiguration, WKNavigationAction) -> WKWebView?)?

    /// Called when the page closes itself with `window.close()`.
    var onRequestClose: (@MainActor () -> Void)?

    private var observations: [NSKeyValueObservation] = []

    /// A tab with no page loaded yet shows the start page.
    var isBlank: Bool { url == nil && !isLoading }

    /// The title to show in the tab list.
    var displayTitle: String {
        if !title.isEmpty { return title }
        if let url { return AddressResolver.displayString(for: url) }
        return "New Tab"
    }

    init(configuration: WKWebViewConfiguration, url: URL? = nil) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()

        webView.allowsBackForwardNavigationGestures = true
        #if os(macOS)
        webView.allowsMagnification = true
        #endif
        webView.navigationDelegate = self
        webView.uiDelegate = self
        #if DEBUG
        webView.isInspectable = true
        #endif

        observeWebView()

        if let url {
            load(url)
        }
    }

    // MARK: - Navigation

    func load(_ url: URL) {
        webView.load(URLRequest(url: url))
    }

    /// Loads whatever the user typed: a URL, a host name or a search.
    func load(userInput: String) {
        guard let url = AddressResolver.url(for: userInput) else { return }
        load(url)
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func reload() {
        if isLoading {
            webView.stopLoading()
        } else {
            webView.reload()
        }
    }

    // MARK: - Private

    private func observeWebView() {
        observations = [
            webView.observe(\.title, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.title = webView.title ?? "" }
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
            }
        }
    }
}

// MARK: - WKNavigationDelegate

extension BrowserTab: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        refreshFavicon()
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
