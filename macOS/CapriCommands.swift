import SwiftUI

/// Menu bar items and keyboard shortcuts. They act on the frontmost Capri window.
struct CapriCommands: Commands {
    @FocusedObject private var window: BrowserWindowState?
    @ObservedObject private var history = HistoryStore.shared
    @ObservedObject private var favicons = FaviconStore.shared
    @ObservedObject private var bookmarks = BookmarkStore.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    /// Longest page title shown in the History and Bookmarks menus.
    static let menuTitleLimit = 40

    var body: some Commands {
        let _ = WindowOpener.shared.use(openWindow: { openWindow(id: $0) }, openSettings: { openSettings() })

        // File
        // Replaces the system's items, which would list private windows a second time.
        CommandGroup(replacing: .newItem) {
            Button("New Window") { openWindow(id: CapriApp.windowID) }
                .keyboardShortcut("n", modifiers: .command)

            Button("New Private Window") { openWindow(id: CapriApp.privateWindowID) }
                .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("New Tab") { window?.newTab() }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(window == nil)

            Button("Open Location…") { window?.focusAddress() }
                .keyboardShortcut("l", modifiers: .command)
                .disabled(window == nil)

            Divider()

            // Listed before the system's Close item, so ⌘W closes a tab first.
            Button("Close Tab") { window?.closeSelectedTab() }
                .keyboardShortcut("w", modifiers: .command)
                .disabled(window == nil)
        }

        CommandGroup(replacing: .printItem) {
            Button("Print…") { window?.printPage() }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(window?.isShowingWebPage != true)
        }

        // Edit
        CommandGroup(after: .pasteboard) {
            Button("Copy Current Address") { window?.copyCurrentURL() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(window?.selectedTab?.displayURL == nil)
            Divider()
            Menu("Find") {
                Button("Find…") { window?.findInPage() }
                    .keyboardShortcut("f", modifiers: .command)
                Button("Find Next") { window?.findAgain(forward: true) }
                    .keyboardShortcut("g", modifiers: .command)
                Button("Find Previous") { window?.findAgain(forward: false) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
            }
            .disabled(window?.isShowingWebPage != true)
        }

        // View
        CommandGroup(before: .toolbar) {
            Button(window?.panel.isPinned == true ? "Unpin Side Panel" : "Pin Side Panel") {
                window?.panel.togglePinned()
            }
            .keyboardShortcut("\\", modifiers: .command)
            .disabled(window == nil)

            Button("Reload Page") { window?.reload() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(window?.selectedTab?.url == nil)
            Button("Reload Without Cache") { window?.reloadWithoutCache() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(window?.selectedTab?.url == nil)
            Button("Stop Loading") { window?.stopLoading() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(window?.selectedTab?.isLoading != true)

            Divider()

            Button("Command Palette…") { window?.togglePalette() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(window == nil)

            Button(window?.selectedTab?.reader.isActive == true ? "Close Reader Mode" : "Open Reader Mode") { window?.toggleReader() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(window?.isShowingWebPage != true)

            Button(window?.tabs.split != nil ? "Close Split View" : "Open Split View") { window?.toggleSplit() }
                .keyboardShortcut("\\", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button("Swap Panes") { window?.tabs.swapSplit() }
                .keyboardShortcut("\\", modifiers: [.command, .option])
                .disabled(window?.tabs.split == nil)
            Button("Go to Other Pane") { window?.selectOtherPane() }
                .keyboardShortcut("\\", modifiers: [.command, .control])
                .disabled(window?.tabs.split == nil)

            Divider()

            let tab = window?.selectedTab
            Button("Actual Size") { tab?.resetZoom() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(tab?.canResetZoom != true)
            Button("Zoom In") { tab?.zoomIn() }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(tab?.canZoomIn != true)
            Button("Zoom Out") { tab?.zoomOut() }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(tab?.canZoomOut != true)

            Divider()

            Button("View Page Source") { window?.viewSource() }
                .keyboardShortcut("u", modifiers: [.command, .option])
                .disabled(window?.isShowingWebPage != true)
            Button("Show or Hide Web Inspector") { window?.toggleInspector() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(window?.isShowingWebPage != true || tab?.webView.canToggleInspector != true)

            Divider()
        }

        // Navigation and tabs
        CommandMenu("History") {
            Button("Back") { window?.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(window == nil)

            Button("Forward") { window?.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(window == nil)

            Divider()

            Button("Show All History") { window?.show(.history) }
                .keyboardShortcut("y", modifiers: .command)
                .disabled(window == nil)

            Button("Reopen Last Closed Tab") { window?.tabs.reopenLastClosed() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(window?.tabs.closedTabs.items.isEmpty ?? true)

            Menu("Recently Closed") {
                let closed = window?.tabs.closedTabs.items ?? []
                if closed.isEmpty {
                    Button("No Recently Closed Tabs") {}.disabled(true)
                }
                ForEach(closed) { item in
                    Button {
                        window?.tabs.reopen(item)
                    } label: {
                        Label {
                            Text(item.title.truncated(to: Self.menuTitleLimit))
                        } icon: {
                            Image(nsImage: favicons.menuImage(for: item.url))
                        }
                        .labelStyle(.titleAndIcon)
                    }
                }
            }
            .disabled(window == nil)

            Divider()

            // Private windows keep no history, so they show none either.
            if window?.isPrivate != true {
                let recent = history.recentPages(limit: 6)
                if !recent.isEmpty {
                    Section("Recently Visited") {
                        ForEach(recent) { entry in
                            Button {
                                window?.openFromMenu(entry.url)
                            } label: {
                                Label {
                                    Text(entry.displayTitle.truncated(to: Self.menuTitleLimit))
                                } icon: {
                                    Image(nsImage: favicons.menuImage(for: entry.url))
                                }
                                .labelStyle(.titleAndIcon)
                            }
                        }
                    }
                }
            }
        }

        CommandMenu("Bookmarks") {
            Button(window.map { BookmarkStore.shared.isBookmarked($0.selectedTab?.url) } == true
                   ? "Edit Bookmark…" : "Add Bookmark…") {
                window?.bookmarkCurrentPage()
            }
            .keyboardShortcut("d", modifiers: .command)
            .disabled(!(window?.canBookmarkCurrentPage ?? false))

            Button("Show All Bookmarks") { window?.show(.bookmarks) }
                .keyboardShortcut("b", modifiers: [.command, .option])
                .disabled(window == nil)

            Divider()

            Button("Import Bookmarks…") { window?.importBookmarks() }
                .disabled(window == nil)
            Button("Export Bookmarks…") { window?.exportBookmarks() }
                .disabled(window == nil || (bookmarks.root.children ?? []).isEmpty)

            if !(bookmarks.root.children ?? []).isEmpty {
                Divider()
                BookmarkMenuItems(nodes: bookmarks.root.children ?? [], favicons: favicons) { url in
                    window?.openFromMenu(url)
                }
            }
        }

        CommandMenu("Workspaces") { WorkspaceMenuItems(window: window) }

        CommandGroup(before: .windowList) {
            Button("Search Tabs…") { window?.overlay = .tabs }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(window == nil)

            let tab = window?.selectedTab
            Button(tab?.isPinned == true ? "Unpin Tab" : "Pin Tab") {
                if let tab { window?.tabs.setPinned(!tab.isPinned, tab) }
            }
            .disabled(tab == nil)
            Button(tab?.isMuted == true ? "Unmute Tab" : "Mute Tab") { tab?.toggleMuted() }
                .disabled(tab?.canMute != true || tab?.isShowingWebPage != true)

            Divider()

            Button("Show Next Tab") { window?.tabs.selectNext() }
                .keyboardShortcut("]", modifiers: [.command, .shift])
                .disabled(window == nil)

            Button("Show Previous Tab") { window?.tabs.selectPrevious() }
                .keyboardShortcut("[", modifiers: [.command, .shift])
                .disabled(window == nil)

            ForEach(1..<10) { number in
                Button("Show Tab \(number)") {
                    guard let tabs = window?.tabs else { return }
                    // ⌘9 always means the last tab, as in Safari.
                    tabs.select(index: number == 9 ? tabs.tabs.count - 1 : number - 1)
                }
                .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
                .disabled(window == nil)
            }

            Divider()
        }
    }
}

/// The workspaces, with the window's own tabs first, as in the side panel's switcher.
private struct WorkspaceMenuItems: View {
    let window: BrowserWindowState?
    @ObservedObject private var store = WorkspaceStore.shared

    var body: some View {
        let isAvailable = window.map { !$0.isPrivate } ?? false
        let current = window?.tabs.workspaceID

        Button("New Workspace…") { window?.workspaceDraft = WorkspaceDraft() }
            .disabled(!isAvailable)
        Button("Edit Workspace…") {
            if let id = current, let workspace = store[id] { window?.workspaceDraft = WorkspaceDraft(workspace) }
        }
        .disabled(current == nil)
        Button("Delete Workspace…") {
            if let id = current, let workspace = store[id] { window?.confirmDelete(workspace) }
        }
        .disabled(current == nil)

        Divider()

        Button("Next Workspace") { window?.openWorkspace(after: 1) }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .control])
            .disabled(!isAvailable || store.workspaces.isEmpty)
        Button("Previous Workspace") { window?.openWorkspace(after: -1) }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .control])
            .disabled(!isAvailable || store.workspaces.isEmpty)

        if !store.workspaces.isEmpty {
            Divider()
            item(BrowserWindowState.ownTabsName, number: 1, isOn: isAvailable && current == nil)
            ForEach(Array(store.workspaces.enumerated()), id: \.element.id) { index, workspace in
                item(workspace.name, number: index + 2, isOn: current == workspace.id)
            }
            .disabled(!isAvailable)
        }
    }

    @ViewBuilder
    private func item(_ name: String, number: Int, isOn: Bool) -> some View {
        let toggle = Toggle(name.truncated(to: CapriCommands.menuTitleLimit), isOn: Binding(
            get: { isOn }, set: { _ in window?.openWorkspace(at: number - 1) }
        ))
        if number < 10 {
            toggle.keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .control)
        } else {
            toggle
        }
    }
}

/// Bookmarks and folders as menu items; folders become submenus, nested as deep as they go.
struct BookmarkMenuItems: View {
    let nodes: [BookmarkNode]
    let favicons: FaviconStore
    let open: (URL) -> Void

    var body: some View {
        ForEach(nodes) { node in
            if node.isFolder {
                Menu {
                    if (node.children ?? []).isEmpty {
                        Button("Empty") {}.disabled(true)
                    } else {
                        AnyView(BookmarkMenuItems(nodes: node.children ?? [], favicons: favicons, open: open))
                    }
                } label: {
                    Label(node.title.truncated(to: CapriCommands.menuTitleLimit), systemImage: "folder")
                        .labelStyle(.titleAndIcon)
                }
            } else if let url = node.url {
                Button {
                    open(url)
                } label: {
                    Label {
                        Text(node.title.truncated(to: CapriCommands.menuTitleLimit))
                    } icon: {
                        Image(nsImage: favicons.menuImage(for: url))
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
        }
    }
}
