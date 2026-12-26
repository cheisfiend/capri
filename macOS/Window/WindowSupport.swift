import AppKit
import Combine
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

/// Has a say in whether a window closes, and leaves everything else to the delegate it had.
@MainActor
final class WindowCloseGuard: NSObject, NSWindowDelegate {
    /// Only used on the main thread, where AppKit asks its delegates everything.
    nonisolated(unsafe) private weak var original: NSWindowDelegate?
    private let mayClose: () -> Bool

    init(_ window: NSWindow, mayClose: @escaping () -> Bool) {
        original = window.delegate
        self.mayClose = mayClose
        super.init()
        window.delegate = self
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        mayClose() && original?.windowShouldClose?(sender) ?? true
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }

    override func forwardingTarget(for selector: Selector!) -> Any? { original }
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
/// is open, sitting inside the panel's header and sliding in and out with it.
///
/// macOS decides where the buttons are, so the panel is laid out around them. An empty
/// unified toolbar makes the title bar taller, which moves the buttons down and in to
/// where the panel's header row is. The toolbar is only attached while the panel shows,
/// so when it hides the top of the page takes clicks again.
@MainActor
final class NativeTrafficLights {

    private weak var window: NSWindow?
    private let toolbar: NSToolbar = {
        let toolbar = NSToolbar(identifier: "CapriTrafficLightsToolbar")
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        return toolbar
    }()
    private var pendingHide: DispatchWorkItem?
    private var observers: Set<AnyCancellable> = []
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
        center.publisher(for: NSWindow.willEnterFullScreenNotification, object: window).sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.window?.toolbar = nil
                self.showButtonsInFullScreen()
            }
        }
        .store(in: &observers)
        center.publisher(for: NSWindow.didExitFullScreenNotification, object: window).sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.setVisible(self.isVisible, animated: false)
            }
        }
        .store(in: &observers)
    }

    private var buttons: [NSButton] {
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window?.standardWindowButton($0) }
    }

    /// Shows or hides the buttons with the panel. With `slides` off they fade where they are.
    func setVisible(_ visible: Bool, animated: Bool = true, slides: Bool = true) {
        guard let window else { return }
        pendingHide?.cancel()
        pendingHide = nil
        isVisible = visible
        // The panel's visibility is applied again when the window leaves full screen.
        guard !window.styleMask.contains(.fullScreen) else { return showButtonsInFullScreen() }

        // Where the buttons are on screen right now, in case they turn around halfway.
        let places = buttons.map(Place.init)
        if visible {
            // Attach the toolbar first, so the jump to their new spot is never seen.
            if window.toolbar == nil { window.toolbar = toolbar }
            buttons.forEach { $0.isHidden = false }
        }
        buttons.forEach { $0.alphaValue = visible ? 1 : 0 }
        guard animated else {
            buttons.forEach { $0.layer?.removeAnimation(forKey: Self.animationKey) }
            if !visible { putAway() }
            return
        }

        let duration = zip(buttons, places).map { button, place in
            animate(button, from: place, visible: visible, slides: slides)
        }.max() ?? 0
        if !visible {
            // Once gone, take the buttons and the tall title bar away, so neither keeps
            // taking clicks over the page.
            let work = DispatchWorkItem { [weak self] in self?.putAway() }
            pendingHide = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
    }

    private static let animationKey = "CapriPanelSlide"

    /// What the screen shows of a button, which can differ from its view while it animates.
    private struct Place {
        var offset: CGFloat = -PanelLayout.hiddenOffset
        var opacity: Float = 0

        @MainActor init(_ button: NSButton) {
            guard !button.isHidden, let shown = button.layer?.presentation(),
                  let offset = shown.value(forKeyPath: "transform.translation.x") as? CGFloat else { return }
            (self.offset, opacity) = (offset, shown.opacity)
        }
    }

    /// Moves a button's picture with the same spring as the panel, and returns how long it takes.
    ///
    /// Only the layer moves. The button itself stays where macOS wants it, so nothing puts it
    /// back halfway, and hovering, clicking and accessibility work as they always do.
    private func animate(_ button: NSButton, from place: Place, visible: Bool, slides: Bool) -> TimeInterval {
        guard let layer = button.layer else { return 0 }
        func spring(_ keyPath: String, from: Any, to: Any) -> CASpringAnimation {
            let spring = CASpringAnimation(keyPath: keyPath)
            let frequency = 2 * Double.pi / SidePanelController.slideResponse
            spring.mass = 1
            spring.stiffness = frequency * frequency
            spring.damping = 2 * SidePanelController.slideDamping * frequency
            (spring.fromValue, spring.toValue) = (from, to)
            spring.duration = spring.settlingDuration
            return spring
        }
        let group = CAAnimationGroup()
        group.animations = [spring("opacity", from: place.opacity, to: visible ? 1 : 0)]
        if slides {
            group.animations?.append(spring("transform.translation.x", from: place.offset, to: visible ? 0 : -PanelLayout.hiddenOffset))
        }
        group.duration = SidePanelController.slideResponse * 1.6
        layer.add(group, forKey: Self.animationKey)
        return group.duration
    }

    private func putAway() {
        buttons.forEach { $0.isHidden = true }
        window?.toolbar = nil
    }

    /// In full screen the buttons belong to the bar that slides down from the top of the
    /// screen, so they no longer follow the panel.
    private func showButtonsInFullScreen() {
        pendingHide?.cancel()
        pendingHide = nil
        buttons.forEach {
            $0.isHidden = false
            $0.alphaValue = 1
            $0.layer?.removeAnimation(forKey: Self.animationKey)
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
