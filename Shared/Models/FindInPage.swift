import Combine
import Foundation
import WebKit

/// Finding text in one tab's page.
@MainActor
final class FindInPage: ObservableObject {

    /// Whether the find bar shows.
    @Published private(set) var isActive = false
    @Published var query = ""
    /// Whether the last search found nothing.
    @Published private(set) var hasNoMatch = false

    /// Fires when the find field should take keyboard focus.
    let focusRequests = PassthroughSubject<Void, Never>()

    /// The page to search: the tab's, or the article in Reader Mode.
    weak var webView: WKWebView?
    private var searchNumber = 0

    init(webView: WKWebView) {
        self.webView = webView
    }

    /// Opens the find bar, or goes back to its field when it is open already.
    func open() {
        isActive = true
        focusRequests.send()
    }

    func close() {
        isActive = false
        hasNoMatch = false
        searchNumber += 1
    }

    /// Searches as the user types, staying on the current match while it still fits.
    func queryChanged() async {
        // WebKit looks after the selection, so start from the front of the match on screen.
        _ = try? await webView?.evaluateJavaScript(
            "window.getSelection().rangeCount && window.getSelection().collapseToStart(); 1", in: nil, contentWorld: .defaultClient
        )
        await find(forward: true)
    }

    func next() async { await find(forward: true) }
    func previous() async { await find(forward: false) }

    private func find(forward: Bool) async {
        searchNumber += 1
        let number = searchNumber
        guard !query.isEmpty else {
            hasNoMatch = false
            return
        }
        let configuration = WKFindConfiguration()
        configuration.backwards = !forward
        configuration.wraps = true
        configuration.caseSensitive = false
        let result = try? await webView?.find(query, configuration: configuration)
        // A newer search, or closing the bar, makes this answer out of date.
        guard number == searchNumber else { return }
        hasNoMatch = result?.matchFound != true
    }
}
