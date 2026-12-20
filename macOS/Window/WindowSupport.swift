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

/// Close, minimize and full screen buttons drawn in SwiftUI, so they live inside the
/// side panel and slide, fade and clip with it.
///
/// AppKit's own buttons cannot be moved for good (the title bar keeps laying them out
/// again), and copies made with `NSWindow.standardWindowButton(_:for:)` lose their group
/// hover and get hidden along with AppKit's on macOS 27. These match the system look:
/// colored while the window is active, grey while it is not, and the ×, − and
/// full screen symbols on all three while the pointer is over any of them.
struct WindowButtons: View {
    var window: () -> NSWindow?

    @State private var isHovering = false
    @Environment(\.controlActiveState) private var activeState

    static let diameter: CGFloat = 12
    static let spacing: CGFloat = 8

    private var showsColor: Bool { isHovering || activeState == .key || activeState == .active }

    var body: some View {
        HStack(spacing: Self.spacing) {
            WindowButton(kind: .close, showsColor: showsColor, showsSymbol: isHovering) {
                window()?.performClose(nil)
            }
            WindowButton(kind: .minimize, showsColor: showsColor, showsSymbol: isHovering) {
                window()?.performMiniaturize(nil)
            }
            WindowButton(kind: .zoom, showsColor: showsColor, showsSymbol: isHovering) {
                // Like the system button: full screen, or zoom with Option held.
                if NSEvent.modifierFlags.contains(.option) {
                    window()?.performZoom(nil)
                } else {
                    window()?.toggleFullScreen(nil)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .contain)
    }
}

private struct WindowButton: View {
    enum Kind {
        case close, minimize, zoom

        var fill: Color {
            switch self {
            case .close: Color(red: 1.00, green: 0.37, blue: 0.34)
            case .minimize: Color(red: 1.00, green: 0.74, blue: 0.18)
            case .zoom: Color(red: 0.16, green: 0.78, blue: 0.25)
            }
        }

        var symbol: String {
            switch self {
            case .close: "xmark"
            case .minimize: "minus"
            case .zoom: "arrow.up.left.and.arrow.down.right"
            }
        }

        var label: String {
            switch self {
            case .close: "Close"
            case .minimize: "Minimize"
            case .zoom: "Full Screen"
            }
        }
    }

    let kind: Kind
    let showsColor: Bool
    let showsSymbol: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            EmptyView()
        }
        .buttonStyle(WindowButtonStyle(kind: kind, showsColor: showsColor, showsSymbol: showsSymbol))
        .accessibilityLabel(kind.label)
    }
}

private struct WindowButtonStyle: ButtonStyle {
    let kind: WindowButton.Kind
    let showsColor: Bool
    let showsSymbol: Bool

    func makeBody(configuration: Configuration) -> some View {
        let size = WindowButtons.diameter
        ZStack {
            Circle()
                .fill(showsColor ? AnyShapeStyle(kind.fill) : AnyShapeStyle(Color.primary.opacity(0.2)))
            Circle()
                .strokeBorder(.black.opacity(showsColor ? 0.12 : 0.06), lineWidth: 0.5)
            if showsSymbol {
                Image(systemName: kind.symbol)
                    .font(.system(size: kind == .zoom ? 6 : 7.5, weight: .bold))
                    .foregroundStyle(.black.opacity(0.55))
            }
            if configuration.isPressed {
                Circle().fill(.black.opacity(0.18))
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
    }
}
