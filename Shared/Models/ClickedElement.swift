import Foundation
import WebKit

/// What was under the pointer when the user opened a page's context menu. WebKit doesn't say,
/// so a small script, kept apart from the page's own, reports it just before the menu opens.
struct ClickedElement: Equatable {
    var link: URL?
    var image: URL?
    var selection = ""

    static let handlerName = "capriContextMenu"
    static let world = WKContentWorld.world(name: "Capri")

    init() {}

    init(message: Any) {
        guard let body = message as? [String: Any] else { return }
        link = (body["link"] as? String).flatMap(URL.init(string:))
        image = (body["image"] as? String).flatMap(URL.init(string:))
        selection = (body["selection"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var script: WKUserScript {
        WKUserScript(source: """
        addEventListener("contextmenu", (event) => {
          const path = event.composedPath();
          const link = path.find((e) => e.localName === "a" && e.href);
          const image = path.find((e) => e.localName === "img");
          webkit.messageHandlers.\(handlerName).postMessage({
            link: link ? String(link.href.baseVal ?? link.href) : null,
            image: image ? image.currentSrc || image.src : null,
            selection: String(getSelection()).slice(0, 500),
          });
        }, true);
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
    }
}

/// Hands each report to the tab it came from.
@MainActor
final class ClickedElementRouter: NSObject, WKScriptMessageHandler {
    weak var store: TabStore?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        store?.tab(for: message.webView)?.clickedElement = ClickedElement(message: message.body)
    }
}
