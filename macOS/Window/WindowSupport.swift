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

/// Moves the window's close, minimize and zoom buttons to a custom spot, so they sit
/// inside the side panel instead of at AppKit's default position.
///
/// AppKit lays the buttons out again whenever the window resizes or changes state,
/// so this re-applies the position after each of those events.
@MainActor
final class TrafficLightPositioner {

    /// Distance from the window's leading edge to the close button.
    let leading: CGFloat
    /// Distance from the window's top edge to the buttons' vertical center.
    let centerY: CGFloat

    private weak var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var spacing: CGFloat?
    private var defaultHeight: CGFloat?

    /// When off, the title bar goes back to its normal height, so a tall title bar
    /// never sits over the top of the page while the panel is hidden.
    var isActive = true {
        didSet { if isActive != oldValue { apply() } }
    }

    init(window: NSWindow, leading: CGFloat, centerY: CGFloat) {
        self.window = window
        self.leading = leading
        self.centerY = centerY

        let names: [Notification.Name] = [
            NSWindow.didResizeNotification,
            NSWindow.didEndLiveResizeNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didExitFullScreenNotification,
            NSWindow.didChangeBackingPropertiesNotification,
        ]
        observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.apply() }
            }
        }
        apply()
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func apply() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window.standardWindowButton($0) }
        guard buttons.count == 3,
              let titlebarView = buttons[0].superview,
              let container = titlebarView.superview else { return }

        // Remember AppKit's own layout the first time through.
        if spacing == nil {
            spacing = buttons[1].frame.minX - buttons[0].frame.minX
            defaultHeight = container.frame.height
        }
        let spacing = spacing ?? 20
        let buttonHeight = buttons[0].frame.height

        // Make the title bar tall enough to hold the buttons at the new height.
        let height = isActive ? centerY * 2 : (defaultHeight ?? 28)
        var containerFrame = container.frame
        containerFrame.size.height = height
        containerFrame.origin.y = window.frame.height - height
        container.frame = containerFrame
        titlebarView.frame = container.bounds

        // The title bar view is not flipped: y counts up from its bottom edge.
        for (index, button) in buttons.enumerated() {
            button.setFrameOrigin(NSPoint(
                x: leading + CGFloat(index) * spacing,
                y: (height - buttonHeight) / 2
            ))
        }
    }
}
