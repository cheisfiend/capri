import AppKit
import SwiftUI

/// Hands the hosting `NSWindow` to SwiftUI code once it exists.
struct WindowAccessor: NSViewRepresentable {
    var onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = AccessorView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view as? AccessorView)?.onWindow = onWindow
    }

    private final class AccessorView: NSView {
        var onWindow: ((NSWindow) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // Defer so callers can update SwiftUI state outside of a view update.
            DispatchQueue.main.async { [weak self] in self?.onWindow?(window) }
        }
    }
}

/// An empty area that drags the window, and zooms it on double-click, like a title bar.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

/// An AppKit visual effect material, for the translucent window background.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blendingMode
    }
}

extension NSWindow {
    /// Fades the close, minimize and zoom buttons in or out with the side panel.
    func setTrafficLightsVisible(_ visible: Bool, animated: Bool = true) {
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { standardWindowButton($0) }
        guard !buttons.isEmpty else { return }

        if visible {
            buttons.forEach { $0.isHidden = false }
        }
        let duration = animated ? 0.18 : 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            buttons.forEach { $0.animator().alphaValue = visible ? 1 : 0 }
        }
        if !visible {
            // Hidden buttons must not stay clickable. Hide them once the fade ends,
            // unless something asked for them back in the meantime.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(duration))
                buttons.forEach { if $0.alphaValue == 0 { $0.isHidden = true } }
            }
        }
    }
}
