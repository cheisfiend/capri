import AppKit
import SwiftUI

/// Reports where the pointer is anywhere in the window, including over the web page.
///
/// SwiftUI hover modifiers do not see the pointer while it is over a `WKWebView`, so this
/// listens to the window's mouse-moved events directly. It never takes clicks.
struct WindowMouseTracker: NSViewRepresentable {
    var onMove: (CGPoint) -> Void
    var onExit: () -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onMove = onMove
        view.onExit = onExit
        return view
    }

    func updateNSView(_ view: TrackingView, context: Context) {
        view.onMove = onMove
        view.onExit = onExit
    }

    final class TrackingView: NSView {
        var onMove: ((CGPoint) -> Void)?
        var onExit: (() -> Void)?

        private var monitor: Any?

        override var isFlipped: Bool { true }

        // Never intercept clicks or scrolling.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            removeMonitor()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.acceptsMouseMovedEvents = true
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved, .mouseEntered]
            ) { [weak self] event in
                self?.handle(event)
                return event
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self,
                userInfo: nil
            ))
        }

        override func mouseExited(with event: NSEvent) {
            onExit?()
        }

        private func handle(_ event: NSEvent) {
            guard let window, event.window === window else { return }
            var point = convert(event.locationInWindow, from: nil)
            // Measure from the leading edge in right-to-left layouts too.
            if userInterfaceLayoutDirection == .rightToLeft {
                point.x = bounds.width - point.x
            }
            onMove?(point)
        }

        private func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}
