import SwiftUI

/// Sizes shared by the panel, the window layout and the traffic light placement.
enum PanelLayout {
    static let width: CGFloat = 280
    /// Gap between the floating panel and the window edges.
    static let inset: CGFloat = 8
    static let padding: CGFloat = 10
    static let cornerRadius: CGFloat = 18
    static let headerHeight: CGFloat = 28
}

/// The floating panel: navigation controls, the address field and the tab list.
struct SidePanel: View {
    @ObservedObject var state: BrowserWindowState
    var addressFocused: FocusState<Bool>.Binding

    private var isFloating: Bool { !state.panel.isPinned }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            if let tab = state.selectedTab {
                AddressField(tab: tab, isFocused: addressFocused, onCommit: {
                    state.focusWebView()
                }, onBookmark: {
                    state.bookmarkCurrentPage()
                })
                .id(tab.id)
            }

            tabList

            NewTabButton { state.newTab() }
        }
        .padding(.horizontal, PanelLayout.padding)
        .padding(.bottom, PanelLayout.padding)
        .panelGlass(cornerRadius: PanelLayout.cornerRadius, isFloating: isFloating,
                    tint: state.isPrivate ? Color.purple : nil)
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
        ScrollView(.vertical) {
            LazyVStack(spacing: 2) {
                ForEach(state.tabs.tabs) { tab in
                    TabRow(
                        tab: tab,
                        isSelected: tab.id == state.tabs.selectedTabID,
                        onSelect: { state.tabs.select(tab) },
                        onClose: {
                            if !state.tabs.close(tab) { state.window?.performClose(nil) }
                        }
                    )
                }
            }
        }
        .scrollIndicators(.never)
        .frame(maxHeight: .infinity, alignment: .top)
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
            help: tab.isLoading ? "Stop" : "Reload (⌘R)"
        ) {
            tab.reload()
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
