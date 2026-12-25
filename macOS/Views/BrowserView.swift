import AppKit
import SwiftUI

/// The content of one Capri window: the page, edge to edge, with the side panel
/// floating over its leading edge.
struct BrowserView: View {
    @StateObject private var state: BrowserWindowState

    init(isPrivate: Bool = false) {
        _state = StateObject(wrappedValue: BrowserWindowState(isPrivate: isPrivate))
    }
    @FocusState private var addressFocused: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let panel = state.panel

        ZStack(alignment: .topLeading) {
            // Only visible beside a pinned panel; drags the window like a title bar.
            WindowDragArea()

            if let tab = state.selectedTab {
                // The page fills the window edge to edge, and makes room for a pinned panel.
                PageView(tab: tab, state: state)
                    .id(tab.id)
                    .padding(.leading, panel.isPinned ? PanelLayout.width + PanelLayout.inset * 2 : 0)
            }

            SidePanel(state: state, addressFocused: $addressFocused)
                .frame(width: PanelLayout.width)
                .padding(PanelLayout.inset)
                .offset(x: panel.isVisible ? 0 : -(PanelLayout.width + PanelLayout.inset + 40))
                .opacity(panel.isVisible ? 1 : 0)
                .allowsHitTesting(panel.isVisible)

            if state.isSearchingTabs {
                SearchOverlay(prompt: "Search open tabs", emptyText: "No matching tabs", rows: tabRows) {
                    state.isSearchingTabs = false
                    state.focusWebView()
                }
                .transition(.opacity)
            }
        }
        .overlay(alignment: .top) {
            if let notice = state.notice {
                Label(notice, systemImage: "checkmark")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .panelGlass(cornerRadius: 16, isFloating: true)
                    .padding(.top, 14)
                    .allowsHitTesting(false)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.14), value: state.isSearchingTabs)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: state.notice)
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
            state.trafficLights?.setVisible(visible)
        }
        .sheet(item: $state.bookmarkDraft) { draft in
            BookmarkEditorSheet(draft: draft)
        }
        .onAppear {
            if !state.isPrivate { LinkRouter.shared.register(state) }
            if state.selectedTab?.isBlank == true { state.focusAddress() }
            // Each window from the last session opens the next one, until all are back.
            if !state.isPrivate, SessionStore.shared.hasWaitingWindows { openWindow(id: CapriApp.windowID) }
        }
    }

    /// The window's tabs that match what is typed in the tab search, or all of them.
    private func tabRows(matching query: String) -> [SearchRow] {
        state.tabs.search(query).map { tab in
            SearchRow(
                id: tab.id.uuidString,
                icon: tab.internalPage.map { .symbol($0.symbolName) } ?? .site(tab.url),
                title: tab.displayTitle,
                detail: tab.internalPage == nil ? AddressResolver.displayString(for: tab.displayURL) : ""
            ) { state.tabs.select(tab) }
        }
    }

    private func configure(_ window: NSWindow) {
        guard state.window !== window else { return }
        state.attach(to: window)

        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = false
        window.tabbingMode = .disallowed

        // Show the real window buttons inside the panel's header, only while it is open.
        let lights = NativeTrafficLights(window: window)
        state.trafficLights = lights
        state.trafficLightsCenterY = lights.centerY
        state.trafficLightsTrailingX = lights.trailingX
        lights.setVisible(state.panel.isVisible, animated: false)
    }
}

/// The selected tab's page, or the start page when the tab is blank.
private struct PageView: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var find: FindInPage
    let state: BrowserWindowState

    init(tab: BrowserTab, state: BrowserWindowState) {
        self.tab = tab
        self.state = state
        find = tab.find
    }

    var body: some View {
        ZStack {
            WebViewContainer(webView: tab.webView, cornerRadius: 0)
                .opacity(tab.internalPage == nil ? 1 : 0)
                .allowsHitTesting(tab.internalPage == nil)

            if tab.isBlank {
                StartPage(isPrivate: tab.isPrivate)
                    .transition(.opacity)
            }

            if let error = tab.loadError, tab.internalPage == nil {
                ErrorPage(error: error, tryAgain: { tab.reload() }, goBack: { tab.dismissError() },
                          continueInsecurely: { tab.loadInsecurely($0) })
                    .safeAreaPadding(.leading, state.panel.isVisible && !state.panel.isPinned
                        ? PanelLayout.width + PanelLayout.inset : 0)
                    .transition(.opacity)
            }

            if let dialog = tab.dialogs.first, tab.internalPage == nil {
                PageDialogView(dialog: dialog) { accepted, text, stopMore in
                    tab.answer(dialog, accepted: accepted, text: text, stopMore: stopMore)
                    if tab.dialogs.isEmpty { state.focusWebView() }
                }
                .id(dialog.id)
                .transition(.opacity)
            }

            if let page = tab.internalPage {
                internalView(for: page)
                    // Capri's own pages make room for the floating panel instead of hiding under it.
                    .safeAreaPadding(.leading, state.panel.isVisible && !state.panel.isPinned
                        ? PanelLayout.width + PanelLayout.inset : 0)
                    .animation(.spring(response: 0.34, dampingFraction: 0.86), value: state.panel.isVisible)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .top) {
            if let request = tab.permissionRequests.first {
                PermissionPrompt(request: request, isPrivate: tab.isPrivate) { allowed, remember in
                    tab.answer(request, allowed: allowed, remember: remember)
                }
                .id(request.id)
                .padding(.top, 14)
                // Centered over the page, clear of the floating panel.
                .padding(.leading, state.panel.isVisible && !state.panel.isPinned
                    ? PanelLayout.width + PanelLayout.inset : 0)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .topTrailing) {
            if find.isActive && tab.isShowingWebPage {
                FindBar(find: find) {
                    find.close()
                    state.focusWebView()
                }
                .padding(12)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.15), value: find.isActive)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: tab.permissionRequests.first?.id)
        .animation(.easeOut(duration: 0.12), value: tab.dialogs.first?.id)
        .animation(.easeOut(duration: 0.2), value: tab.isBlank)
        .animation(.easeOut(duration: 0.15), value: tab.internalPage)
        .onChange(of: tab.isBlank, initial: true) { _, blank in
            state.panel.setShowingBlankTab(blank)
        }
    }

    @ViewBuilder
    private func internalView(for page: InternalPage) -> some View {
        switch page {
        case .history:
            HistoryPage(
                open: { tab.load($0) },
                openInNewTab: { state.openInNewTab($0, select: false) }
            )
        case .bookmarks:
            BookmarksPage(
                open: { tab.load($0) },
                openInNewTab: { state.openInNewTab($0, select: false) }
            )
        }
    }
}
