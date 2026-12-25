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

/// Shows the window's real close, minimize and zoom buttons only while the side panel
/// is open, sitting inside the panel's header.
///
/// macOS will not let the buttons be moved or slid around, so the panel is laid out
/// around them instead. An empty unified toolbar makes the title bar taller, which
/// moves the buttons down and in to where the panel's header row is. The toolbar is
/// only attached while the panel shows, so when it hides the top of the page takes
/// clicks again. The buttons fade with the panel rather than slide with it.
@MainActor
final class NativeTrafficLights {

    static let fadeDuration: TimeInterval = 0.18

    private weak var window: NSWindow?
    private let toolbar: NSToolbar = {
        let toolbar = NSToolbar(identifier: "CapriTrafficLightsToolbar")
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        return toolbar
    }()
    private var pendingHide: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var isVisible = false

    /// Where the buttons end up with the toolbar attached, measured from the window's
    /// top-left corner: the vertical center of the row and the zoom button's trailing edge.
    private(set) var centerY: CGFloat = 26
    private(set) var trailingX: CGFloat = 76

    init(window: NSWindow) {
        self.window = window
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        measure()

        // In full screen macOS shows the buttons in its own top bar, and the toolbar
        // would only cover the top of the panel. Take it away there; put it back after.
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.window?.toolbar = nil
                self.showButtonsInFullScreen()
            }
        })
        observers.append(center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.setVisible(self.isVisible, animated: false)
            }
        })
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    private var buttons: [NSButton] {
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window?.standardWindowButton($0) }
    }

    func setVisible(_ visible: Bool, animated: Bool = true) {
        guard let window else { return }
        pendingHide?.cancel()
        pendingHide = nil
        isVisible = visible
        // The panel's visibility is applied again when the window leaves full screen.
        guard !window.styleMask.contains(.fullScreen) else { return showButtonsInFullScreen() }
        let duration = animated ? Self.fadeDuration : 0

        if visible {
            // Attach the toolbar while the buttons are still transparent, so the
            // move to their new spot is never seen.
            if window.toolbar == nil { window.toolbar = toolbar }
            buttons.forEach { $0.isHidden = false }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                buttons.forEach { $0.animator().alphaValue = 1 }
            }
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = duration
                buttons.forEach { $0.animator().alphaValue = 0 }
            }
            // Once faded, take the buttons and the tall title bar away, so neither
            // keeps taking clicks over the page.
            let work = DispatchWorkItem { [weak self] in
                guard let self, let window = self.window else { return }
                self.buttons.forEach { $0.isHidden = true }
                window.toolbar = nil
            }
            pendingHide = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
    }

    /// In full screen the buttons belong to the bar that slides down from the top of the
    /// screen, so they no longer follow the panel.
    private func showButtonsInFullScreen() {
        pendingHide?.cancel()
        pendingHide = nil
        buttons.forEach {
            $0.isHidden = false
            $0.alphaValue = 1
        }
    }

    /// Reads where AppKit puts the buttons with the toolbar attached.
    private func measure() {
        guard let window else { return }
        let hadToolbar = window.toolbar != nil
        if !hadToolbar { window.toolbar = toolbar }
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        if let close = window.standardWindowButton(.closeButton),
           let zoom = window.standardWindowButton(.zoomButton),
           let superview = close.superview {
            let closeFrame = superview.convert(close.frame, to: nil)
            let zoomFrame = superview.convert(zoom.frame, to: nil)
            let height = window.contentView?.superview?.bounds.height ?? window.frame.height
            centerY = height - closeFrame.midY
            trailingX = zoomFrame.maxX
        }
        if !hadToolbar { window.toolbar = nil }
    }
}
