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
    static let standardButtonTypes: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]

    /// Hides AppKit's own close, minimize and zoom buttons. Capri draws its own set
    /// inside the side panel (see `WindowButtons`), so they move with the panel.
    func hideStandardWindowButtons() {
        for type in Self.standardButtonTypes {
            standardWindowButton(type)?.isHidden = true
        }
    }
}

/// Real macOS close, minimize and zoom buttons that live inside a SwiftUI view.
///
/// The buttons come from `NSWindow.standardWindowButton(_:for:)`, so they look and behave like
/// the system ones: colors, the inactive-window grey, and the symbols that appear on hover.
struct WindowButtons: NSViewRepresentable {
    func makeNSView(context: Context) -> ButtonsView { ButtonsView() }
    func updateNSView(_ view: ButtonsView, context: Context) {}

    final class ButtonsView: NSView {
        private let buttons: [NSButton]
        private let spacing: CGFloat = 6
        private var isMouseInside = false {
            didSet {
                if isMouseInside != oldValue { buttons.forEach { $0.needsDisplay = true } }
            }
        }

        init() {
            let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
            buttons = NSWindow.standardButtonTypes.compactMap {
                NSWindow.standardWindowButton($0, for: style)
            }
            super.init(frame: .zero)

            var x: CGFloat = 0
            for button in buttons {
                button.setFrameOrigin(NSPoint(x: x, y: 0))
                addSubview(button)
                x += button.frame.width + spacing
            }
            setFrameSize(intrinsicContentSize)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override var intrinsicContentSize: NSSize {
            guard let last = buttons.last else { return .zero }
            return NSSize(width: last.frame.maxX, height: buttons.map(\.frame.height).max() ?? 0)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            let actions: [Selector] = [
                #selector(NSWindow.performClose(_:)),
                #selector(NSWindow.performMiniaturize(_:)),
                #selector(NSWindow.performZoom(_:)),
            ]
            for (button, action) in zip(buttons, actions) where button.target == nil && button.action == nil {
                button.target = window
                button.action = action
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

        override func mouseEntered(with event: NSEvent) { isMouseInside = true }
        override func mouseExited(with event: NSEvent) { isMouseInside = false }

        /// AppKit asks the buttons' superview whether the pointer is over the group,
        /// to decide when to draw the close/minimize/zoom symbols.
        @objc func _mouseInGroup(_ button: NSButton) -> Bool { isMouseInside }
    }
}
