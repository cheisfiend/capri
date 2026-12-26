import Foundation
import WebKit

/// What was under the pointer when the user opened a page's context menu. WebKit doesn't say,
/// so a small script, kept apart from the page's own, reports it just before the menu opens.
struct ClickedElement: Equatable {
    var link: URL?
    var image: URL?
    var selection = ""

    static let handlerName = "capriContextMenu"
    @MainActor static let world = WKContentWorld.world(name: "Capri")

    init() {}

    init(message: Any) {
        guard let body = message as? [String: Any] else { return }
        link = (body["link"] as? String).flatMap(URL.init(string:))
        image = (body["image"] as? String).flatMap(URL.init(string:))
        selection = (body["selection"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor static var script: WKUserScript {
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
        // The page can't see or change this, and events it makes up itself aren't trusted.
        for (const type of ["pointerdown", "pointerup", "click", "keydown", "touchend"]) {
          addEventListener(type, (event) => { if (event.isTrusted) \(gestureTime) = performance.now(); }, true);
        }
        """, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
    }
}

extension ClickedElement {
    /// Where the script keeps the time of the user's last click or key press in the frame.
    static let gestureTime = "globalThis.capriGestureTime"

    /// Whether the user clicked or typed in a frame within the last few seconds.
    @MainActor
    static func hadRecentGesture(in frame: WKFrameInfo, of webView: WKWebView) async -> Bool {
        let script = "return performance.now() - (\(gestureTime) ?? -Infinity) < 5000"
        let result = try? await webView.callAsyncJavaScript(script, in: frame, contentWorld: world)
        return result as? Bool == true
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
