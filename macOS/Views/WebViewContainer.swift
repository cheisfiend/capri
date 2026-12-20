import AppKit
import SwiftUI
import WebKit

/// Shows the selected tab's `WKWebView`, swapping it in place when the tab changes.
/// Each tab keeps its own web view, so switching tabs never reloads a page.
struct WebViewContainer: NSViewRepresentable {
    let webView: WKWebView
    var cornerRadius: CGFloat = 10

    func makeNSView(context: Context) -> ContainerView {
        let container = ContainerView()
        container.wantsLayer = true
        container.layer?.masksToBounds = true
        container.layer?.cornerCurve = .continuous
        return container
    }

    func updateNSView(_ container: ContainerView, context: Context) {
        container.layer?.cornerRadius = cornerRadius
        container.show(webView)
    }

    final class ContainerView: NSView {
        private weak var current: WKWebView?

        func show(_ webView: WKWebView) {
            guard current !== webView else { return }
            current?.removeFromSuperview()
            webView.frame = bounds
            webView.autoresizingMask = [.width, .height]
            addSubview(webView)
            current = webView
        }
    }
}
