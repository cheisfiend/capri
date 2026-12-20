import AppKit
import SwiftUI

/// The content of one Capri window: the page, framed by a thin translucent border,
/// with the side panel floating over its leading edge.
struct BrowserView: View {
    @StateObject private var state = BrowserWindowState()
    @FocusState private var addressFocused: Bool

    static let panelWidth: CGFloat = 280
    static let inset: CGFloat = 8

    var body: some View {
        let panel = state.panel

        ZStack(alignment: .topLeading) {
            // The border around the page drags the window, like a title bar.
            WindowDragArea()

            if let tab = state.selectedTab {
                PageView(tab: tab, panel: panel)
                    .id(tab.id)
                    .padding(Self.inset)
                    .padding(.leading, panel.isPinned ? Self.panelWidth + Self.inset : 0)
            }

            SidePanel(
                state: state,
                addressFocused: $addressFocused,
                topInset: Self.inset,
                leadingInset: Self.inset
            )
            .frame(width: Self.panelWidth)
            .padding(Self.inset)
            .offset(x: panel.isVisible ? 0 : -(Self.panelWidth + Self.inset + 40))
            .opacity(panel.isVisible ? 1 : 0)
            .allowsHitTesting(panel.isVisible)
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: panel.isVisible)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: panel.isPinned)
        .background(VisualEffectBackground())
        .background(
            WindowMouseTracker(
                onMove: { point in
                    state.panel.pointerMoved(to: point, panelWidth: Self.panelWidth + Self.inset)
                },
                onExit: { state.panel.pointerExitedWindow() }
            )
        )
        .background(WindowAccessor(onWindow: configure))
        .ignoresSafeArea()
        .frame(minWidth: 720, minHeight: 460)
        .focusedSceneObject(state)
        .onReceive(state.focusAddressRequests) { _ in
            // Let the panel mount its field before focusing it.
            DispatchQueue.main.async { addressFocused = true }
        }
        .onChange(of: addressFocused) { _, focused in
            state.panel.isEditingAddress = focused
        }
        .onChange(of: panel.isVisible) { _, visible in
            state.window?.setTrafficLightsVisible(visible)
        }
        .onAppear {
            if state.selectedTab?.isBlank == true { state.focusAddress() }
        }
    }

    private func configure(_ window: NSWindow) {
        guard state.window !== window else { return }
        state.window = window

        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = false
        window.tabbingMode = .disallowed

        // Line the panel header up with the traffic lights.
        if let close = window.standardWindowButton(.closeButton),
           let zoom = window.standardWindowButton(.zoomButton),
           let superview = close.superview {
            let closeFrame = superview.convert(close.frame, to: nil)
            let zoomFrame = superview.convert(zoom.frame, to: nil)
            state.trafficLightsCenterY = window.frame.height - closeFrame.midY
            state.trafficLightsTrailingX = zoomFrame.maxX
        }

        window.setTrafficLightsVisible(state.panel.isVisible, animated: false)
    }
}

/// The selected tab's page, or the start page when the tab is blank.
private struct PageView: View {
    @ObservedObject var tab: BrowserTab
    let panel: SidePanelController

    var body: some View {
        ZStack {
            WebViewContainer(webView: tab.webView)

            if tab.isBlank {
                StartPage()
                    .transition(.opacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.10), radius: 1.5, x: 0, y: 0.5)
        .animation(.easeOut(duration: 0.2), value: tab.isBlank)
        .onChange(of: tab.isBlank, initial: true) { _, blank in
            panel.isShowingBlankTab = blank
        }
    }
}
