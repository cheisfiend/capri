import SwiftUI

/// Sizes shared by the panel, the window layout and the traffic light placement.
enum PanelLayout {
    static let width: CGFloat = 280
    /// Gap between the floating panel and the window edges.
    static let inset: CGFloat = 8
    static let padding: CGFloat = 10
    static let cornerRadius: CGFloat = 18
    static let headerHeight: CGFloat = 28
    /// How far the panel moves to be out of sight, shadow included.
    static let hiddenOffset: CGFloat = width + inset + 40
}

/// The floating panel: navigation controls, the address field and the tab list.
struct SidePanel: View {
    @ObservedObject var state: BrowserWindowState
    var addressFocused: FocusState<Bool>.Binding

    @StateObject private var suggester = AddressSuggester()
    @State private var draggedTab: BrowserTab?

    private var isFloating: Bool { !state.panel.isPinned }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            if let tab = state.selectedTab {
                AddressField(
                    tab: tab, isFocused: addressFocused, suggester: suggester,
                    onOpen: open,
                    onCancel: { state.focusWebView() },
                    onBeginEditing: { state.gatherSuggestions(for: suggester) },
                    onBookmark: { state.bookmarkCurrentPage() }
                )
                .id(tab.id)
            }

            WorkspaceTitle(tabs: state.tabs)

            SuggestionsOrTabs(suggester: suggester, open: { open($0, text: suggester.query) }) { tabList }

            DownloadsList(downloads: state.tabs.downloads)

            NewTabButton { state.newTab() }

            WorkspaceSwitcher(state: state)
        }
        .padding(.horizontal, PanelLayout.padding)
        .padding(.bottom, PanelLayout.padding)
        .panelGlass(cornerRadius: PanelLayout.cornerRadius, isFloating: isFloating,
                    tint: state.isPrivate ? Color.purple : nil)
    }

    private func open(_ suggestion: AddressSuggestion?, text: String) {
        suggester.end()
        addressFocused.wrappedValue = false
        state.open(suggestion, typed: text)
        state.focusWebView()
    }

    // MARK: - Header

    private var header: some View {
        // The window's real close, minimize and zoom buttons appear at the start of this
        // row (see NativeTrafficLights): keep room for them and center the row on them.
        let topPadding = max(0, state.trafficLightsCenterY - PanelLayout.inset - PanelLayout.headerHeight / 2)
        let leadingRoom = max(0, state.trafficLightsTrailingX - PanelLayout.inset - PanelLayout.padding + 8)

        return HStack(spacing: 2) {
            Spacer(minLength: leadingRoom)
            if state.isPrivate {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.purple)
                    .help("Private Window: no history, and website data is erased when it closes")
                    .accessibilityLabel("Private Window")
                Spacer(minLength: 4)
            }
            if let tab = state.selectedTab {
                NavigationButtons(tab: tab)
            }
            PanelIconButton(
                systemName: "sidebar.left",
                help: state.panel.isPinned ? "Unpin Side Panel (⌘\\)" : "Pin Side Panel (⌘\\)",
                isActive: state.panel.isPinned
            ) {
                state.panel.togglePinned()
            }
        }
        .frame(height: PanelLayout.headerHeight)
        .padding(.top, topPadding)
        .background(WindowDragArea())
    }

    // MARK: - Tabs

    private var tabList: some View {
        VStack(spacing: 10) {
            if !state.tabs.pinnedTabs.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                    ForEach(state.tabs.pinnedTabs) { tab in
                        PinnedTab(tab: tab, isSelected: tab.id == state.tabs.selectedTabID, state: state)
                            .modifier(TabDragging(tab: tab, tabs: state.tabs, dragged: $draggedTab))
                    }
                }
            }

            ScrollView(.vertical) {
                LazyVStack(spacing: 2) {
                    ForEach(state.tabs.unpinnedTabs) { tab in
                        TabRow(tab: tab, isSelected: tab.id == state.tabs.selectedTabID, state: state)
                            .modifier(TabDragging(tab: tab, tabs: state.tabs, dragged: $draggedTab))
                    }
                }
            }
            .scrollIndicators(.never)
            .frame(maxHeight: .infinity, alignment: .top)
            // Dropping below the last tab moves it to the end.
            .background(Color.clear.contentShape(Rectangle())
                .onDrop(of: [.capriTab], delegate: TabDrop(target: nil, tabs: state.tabs, dragged: $draggedTab)))
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: state.tabs.tabs.map(\.id))
    }
}

/// The tab list, giving way to suggestions while the user types an address.
private struct SuggestionsOrTabs<Tabs: View>: View {
    @ObservedObject var suggester: AddressSuggester
    let open: (AddressSuggestion?) -> Void
    @ViewBuilder let tabs: Tabs

    var body: some View {
        ZStack(alignment: .top) {
            if suggester.isActive {
                SuggestionList(suggester: suggester, open: open)
                    .transition(.opacity)
            } else {
                tabs.transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: suggester.isActive)
    }
}

/// The name of the workspace on screen, above its tabs.
private struct WorkspaceTitle: View {
    @ObservedObject var tabs: TabStore
    @ObservedObject private var store = WorkspaceStore.shared

    var body: some View {
        if let id = tabs.workspaceID, let workspace = store[id] {
            Text(workspace.name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.bottom, -4)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

// MARK: - Navigation buttons

private struct NavigationButtons: View {
    @ObservedObject var tab: BrowserTab

    var body: some View {
        PanelIconButton(systemName: "chevron.left", help: "Back (⌘[)") { tab.goBack() }
            .disabled(!tab.canGoBackOverall)
        PanelIconButton(systemName: "chevron.right", help: "Forward (⌘])") { tab.goForward() }
            .disabled(!tab.canGoForward)
        PanelIconButton(
            systemName: tab.isLoading ? "xmark" : "arrow.clockwise",
            help: tab.isLoading ? "Stop (⌘.)" : "Reload (⌘R)"
        ) {
            tab.reloadOrStop()
        }
        .disabled(tab.url == nil || tab.internalPage != nil)
    }
}

// MARK: - Building blocks

/// A small, quiet icon button that shows a soft highlight on hover.
struct PanelIconButton: View {
    let systemName: String
    var help: String
    var isActive = false
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 26)
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(isHovering && isEnabled ? 0.08 : 0))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.35)
        .onHover { isHovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct NewTabButton: View {
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 16)
                Text("New Tab")
                Spacer()
                Text("⌘T")
                    .foregroundStyle(.tertiary)
            }
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(isHovering ? 0.06 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
