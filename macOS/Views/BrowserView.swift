import AppKit
import SwiftUI

/// The content of one Capri window: the page, edge to edge, with the side panel
/// floating over its leading edge.
struct BrowserView: View {
    @StateObject private var state: BrowserWindowState

    init(isPrivate: Bool = false) {
        _state = StateObject(wrappedValue: BrowserWindowState(isPrivate: isPrivate))
    }
    @ObservedObject private var storage = StorageProblems.shared
    @FocusState private var addressFocused: Bool
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let panel = state.panel

        ZStack(alignment: .topLeading) {
            // Only visible beside a pinned panel; drags the window like a title bar.
            WindowDragArea()

            // The page fills the window edge to edge, and makes room for a pinned panel.
            PagePanes(state: state)
                .padding(.leading, panel.isPinned ? PanelLayout.width + PanelLayout.inset * 2 : 0)

            SidePanel(state: state, addressFocused: $addressFocused)
                .frame(width: PanelLayout.width)
                .padding(PanelLayout.inset)
                .offset(x: panel.isVisible || reduceMotion ? 0 : -PanelLayout.hiddenOffset)
                .opacity(panel.isVisible ? 1 : 0)
                .allowsHitTesting(panel.isVisible)

            switch state.overlay {
            case .tabs:
                SearchOverlay(prompt: "Search open tabs", emptyText: "No matching tabs", rows: tabRows, onClose: closeOverlay)
                    .transition(.opacity)
            case .palette:
                CommandPalette(state: state, onClose: closeOverlay)
                    .transition(.opacity)
            case nil:
                EmptyView()
            }
        }
        .overlay(alignment: .top) {
            if let notice = state.notice {
                HStack(spacing: 12) {
                    Label(notice, systemImage: "checkmark")
                    if state.undoNotice != nil {
                        Button("Undo") { state.undoFromNotice() }
                            .buttonStyle(.plain)
                            .foregroundStyle(.tint)
                    }
                }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .panelGlass(cornerRadius: 16, isFloating: true)
                    .padding(.top, 14)
                    .allowsHitTesting(state.undoNotice != nil)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            if let problem = storage.current {
                StorageNotice(problem: problem) { storage.dismiss() }
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: storage.current)
        .animation(.easeOut(duration: 0.14), value: state.overlay)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: state.notice)
        .background(VisualEffectBackground())
        .background(
            WindowMouseTracker(
                onMove: { point in
                    state.panel.pointerMoved(to: point, panelWidth: PanelLayout.width + PanelLayout.inset)
                },
                onExit: { state.panel.pointerExitedWindow() },
                onPress: selectPane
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
        .onChange(of: state.tabs.selectedTabID) {
            // A shortcut or menu item went somewhere else while the overlay was open.
            state.overlay = nil
        }
        .onChange(of: panel.isVisible) { _, visible in
            state.trafficLights?.setVisible(visible, slides: !reduceMotion)
        }
        .sheet(item: $state.bookmarkDraft) { draft in
            BookmarkEditorSheet(draft: draft) { removed in
                state.show(notice: "Bookmark Removed") { BookmarkStore.shared.restore(removed) }
            }
        }
        .sheet(item: $state.workspaceDraft) { draft in
            WorkspaceEditor(draft: draft) { state.save($0) }
        }
        .onAppear {
            if !state.isPrivate { LinkRouter.shared.register(state) }
            if state.selectedTab?.isBlank == true { state.focusAddress() }
            // Each window from the last session opens the next one, until all are back.
            if !state.isPrivate, SessionStore.shared.hasWaitingWindows { openWindow(id: CapriApp.windowID) }
        }
    }

    private func closeOverlay() {
        state.overlay = nil
        state.focusWebView()
    }

    /// A click in a pane of the split view gives it the focus.
    private func selectPane(at point: CGPoint) {
        guard let split = state.tabs.split, state.overlay == nil, let width = state.window?.contentView?.bounds.width else { return }
        let panel = PanelLayout.width + PanelLayout.inset * 2
        let start = state.panel.isPinned ? panel : 0
        guard point.x > start, !(state.panel.isVisible && point.x < panel) else { return }
        let divider = start + (width - start) * state.splitFraction
        guard abs(point.x - divider) > PagePanes.dividerWidth else { return }
        let id = point.x < divider ? split.leading : split.trailing
        if let tab = state.tabs.tabs.first(where: { $0.id == id }) { state.tabs.select(tab) }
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

/// Says that one of Capri's own files was damaged or couldn't be saved. Stays until dismissed.
private struct StorageNotice: View {
    let problem: StorageProblems.Problem
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .foregroundStyle(.secondary)
            Text(problem.message)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let file = problem.file {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
            Button("OK", action: dismiss)
        }
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(width: 520)
        .panelGlass(cornerRadius: 16, isFloating: true)
        .accessibilityElement(children: .contain)
    }
}

/// The page on screen, or two side by side in a split view.
private struct PagePanes: View {
    @ObservedObject var state: BrowserWindowState
    @State private var startFraction: Double?
    @State private var isHoveringDivider = false

    static let dividerWidth: CGFloat = 7

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, first = (width * state.splitFraction).rounded()
            let gap = Self.dividerWidth

            ZStack(alignment: .topLeading) {
                // One list whether split or not, so opening, closing and swapping never rebuild a page.
                ForEach(panes) { tab in
                    let isTrailing = tab.id == state.tabs.split?.trailing
                    let isSplit = state.tabs.split != nil
                    PageView(tab: tab, state: state, isSelected: tab.id == state.tabs.selectedTabID,
                             panelInset: isTrailing || !state.panel.isVisible || state.panel.isPinned
                                 ? 0 : PanelLayout.width + PanelLayout.inset)
                        .overlay(alignment: .top) {
                            if isSplit && tab.id == state.tabs.selectedTabID {
                                Rectangle().fill(.tint).frame(height: 2).allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(width: !isSplit ? width : isTrailing ? width - first - gap / 2 : first - gap / 2)
                        .padding(.leading, isTrailing ? first + gap / 2 : 0)
                }

                if state.tabs.split != nil {
                    divider(in: width).padding(.leading, first - gap / 2)
                }
            }
            .coordinateSpace(name: "panes")
        }
    }

    private var panes: [BrowserTab] {
        guard let split = state.tabs.split else { return state.selectedTab.map { [$0] } ?? [] }
        return state.tabs.tabs.filter { split.contains($0.id) }
    }

    /// Drags to resize the panes. A double-click makes them equal again.
    private func divider(in width: CGFloat) -> some View {
        Color.clear
            .overlay {
                Capsule()
                    .fill(Color.primary.opacity(isHoveringDivider || startFraction != nil ? 0.45 : 0.18))
                    .frame(width: 3, height: 36)
            }
            .frame(width: Self.dividerWidth)
            .contentShape(Rectangle().inset(by: -2))
            .onHover { inside in
                guard inside != isHoveringDivider else { return }
                isHoveringDivider = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                // Closed with a shortcut while the pointer was on it.
                if isHoveringDivider { NSCursor.pop() }
                isHoveringDivider = false
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("panes"))
                    .onChanged { drag in
                        let start = startFraction ?? state.splitFraction
                        startFraction = start
                        state.splitFraction = min(max(start + drag.translation.width / width, 0.25), 0.75)
                    }
                    .onEnded { _ in startFraction = nil }
            )
            .onTapGesture(count: 2) { state.splitFraction = 0.5 }
            .animation(.easeOut(duration: 0.12), value: isHoveringDivider)
            .accessibilityElement()
            .accessibilityLabel("Split View divider")
            .accessibilityValue("\(Int(state.splitFraction * 100)) percent")
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 0.05 : -0.05
                state.splitFraction = min(max(state.splitFraction + step, 0.25), 0.75)
            }
    }
}

/// One tab's page, or the start page when the tab is blank.
private struct PageView: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject private var find: FindInPage
    @ObservedObject private var reader: ReaderMode
    let state: BrowserWindowState
    /// Whether the tab is the window's selected one; in a split view the other pane isn't.
    let isSelected: Bool
    /// How much of the pane's leading edge the floating panel covers.
    let panelInset: CGFloat

    init(tab: BrowserTab, state: BrowserWindowState, isSelected: Bool, panelInset: CGFloat) {
        self.tab = tab
        self.state = state
        self.isSelected = isSelected
        self.panelInset = panelInset
        find = tab.find
        reader = tab.reader
    }

    var body: some View {
        ZStack {
            WebViewContainer(webView: tab.webView, cornerRadius: 0)
                .opacity(tab.internalPage == nil ? 1 : 0)
                .allowsHitTesting(tab.internalPage == nil)
                // Out of reach under the article in Reader Mode.
                .accessibilityHidden(reader.isActive)

            if let article = reader.webView, tab.isShowingWebPage {
                WebViewContainer(webView: article, cornerRadius: 0)
                    .transition(.opacity)
            }

            if tab.isBlank {
                StartPage(isPrivate: tab.isPrivate)
                    .transition(.opacity)
            }

            if let error = tab.loadError, tab.internalPage == nil {
                ErrorPage(error: error, tryAgain: { tab.reload() }, goBack: { tab.dismissError() },
                          continueInsecurely: { tab.loadInsecurely($0) },
                          search: { SettingsStore.shared.values.searchURL(for: $0).map(tab.load) })
                    .safeAreaPadding(.leading, panelInset)
                    .transition(.opacity)
            }

            if let dialog = tab.dialogs.first, tab.internalPage == nil {
                PageDialogView(dialog: dialog, isSelected: isSelected, takeFocus: { state.takeFocus(from: tab) }) { accepted, text, stopMore in
                    tab.answer(dialog, accepted: accepted, text: text, stopMore: stopMore)
                    if tab.dialogs.isEmpty { state.focusWebView() }
                }
                .id(dialog.id)
                .transition(.opacity)
            }

            if let request = tab.signInRequests.first, tab.internalPage == nil {
                SignInView(request: request, isSelected: isSelected, takeFocus: { state.takeFocus(from: tab) }) { user, password in
                    tab.signIn(request, user: user, password: password)
                } onCancel: {
                    tab.declineSignIn(request)
                }
                .id(request.id)
                .transition(.opacity)
            }

            if let page = tab.internalPage {
                internalView(for: page)
                    // Capri's own pages make room for the floating panel instead of hiding under it.
                    .safeAreaPadding(.leading, panelInset)
                    .animation(.spring(response: 0.34, dampingFraction: 0.86), value: panelInset)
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
                .padding(.leading, panelInset)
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
            } else if reader.isActive && tab.isShowingWebPage {
                ReaderControls { reader.close() }
                    .padding(12)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: find.isActive)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: tab.permissionRequests.first?.id)
        .animation(.easeOut(duration: 0.12), value: tab.dialogs.first?.id)
        .animation(.easeOut(duration: 0.12), value: tab.signInRequests.first?.id)
        .animation(.easeOut(duration: 0.2), value: tab.isBlank)
        .animation(.easeOut(duration: 0.15), value: tab.internalPage)
        .animation(.easeOut(duration: 0.18), value: reader.isActive)
        .onChange(of: [tab.isBlank, isSelected], initial: true) { _, _ in
            if isSelected { state.panel.setShowingBlankTab(tab.isBlank) }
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
