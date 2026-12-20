import AppKit
import SwiftUI

/// The content of one Capri window: the page, edge to edge, with the side panel
/// floating over its leading edge.
struct BrowserView: View {
    @StateObject private var state = BrowserWindowState()
    @FocusState private var addressFocused: Bool

    var body: some View {
        let panel = state.panel

        ZStack(alignment: .topLeading) {
            // Only visible beside a pinned panel; drags the window like a title bar.
            WindowDragArea()

            if let tab = state.selectedTab {
                // The page fills the window edge to edge, and makes room for a pinned panel.
                PageView(tab: tab, panel: panel)
                    .id(tab.id)
                    .padding(.leading, panel.isPinned ? PanelLayout.width + PanelLayout.inset * 2 : 0)
            }

            SidePanel(state: state, addressFocused: $addressFocused)
                .frame(width: PanelLayout.width)
                .padding(PanelLayout.inset)
                .offset(x: panel.isVisible ? 0 : -(PanelLayout.width + PanelLayout.inset + 40))
                .opacity(panel.isVisible ? 1 : 0)
                .allowsHitTesting(panel.isVisible)
        }
        .background(VisualEffectBackground())
        .background(
            WindowMouseTracker(
                onMove: { point in
                    state.panel.pointerMoved(to: point, panelWidth: PanelLayout.width + PanelLayout.inset)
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
            state.panel.setEditingAddress(focused)
        }
        .onChange(of: panel.isVisible) { _, visible in
            if visible { state.trafficLights?.isActive = true }
            state.window?.setTrafficLightsVisible(visible)
            if !visible {
                // Shrink the title bar back once the buttons have faded out.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    if !state.panel.isVisible { state.trafficLights?.isActive = false }
                }
            }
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

        // Seat the traffic lights inside the panel, centered on its header row.
        state.trafficLights = TrafficLightPositioner(
            window: window,
            leading: PanelLayout.trafficLightsLeading,
            centerY: PanelLayout.headerCenterY
        )
        state.trafficLights?.isActive = state.panel.isVisible

        window.setTrafficLightsVisible(state.panel.isVisible, animated: false)
    }
}

/// The selected tab's page, or the start page when the tab is blank.
private struct PageView: View {
    @ObservedObject var tab: BrowserTab
    let panel: SidePanelController

    var body: some View {
        ZStack {
            WebViewContainer(webView: tab.webView, cornerRadius: 0)

            if tab.isBlank {
                StartPage()
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: tab.isBlank)
        .onChange(of: tab.isBlank, initial: true) { _, blank in
            panel.setShowingBlankTab(blank)
        }
    }
}
