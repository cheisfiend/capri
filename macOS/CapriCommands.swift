import SwiftUI

/// Menu bar items and keyboard shortcuts. They act on the frontmost Capri window.
struct CapriCommands: Commands {
    @FocusedObject private var window: BrowserWindowState?
    @ObservedObject private var history = HistoryStore.shared
    @ObservedObject private var favicons = FaviconStore.shared
    @ObservedObject private var bookmarks = BookmarkStore.shared
    @Environment(\.openWindow) private var openWindow

    /// Longest page title shown in the History and Bookmarks menus.
    static let menuTitleLimit = 40

    var body: some Commands {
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

            Divider()

            let tab = window?.selectedTab
            Button("Actual Size") { tab?.resetZoom() }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(tab?.canZoom != true || tab?.zoom == 1)
            Button("Zoom In") { tab?.zoomIn() }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(tab?.canZoom != true || tab?.zoom == PageZoom.levels.last)
            Button("Zoom Out") { tab?.zoomOut() }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(tab?.canZoom != true || tab?.zoom == PageZoom.levels.first)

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

            if !(bookmarks.root.children ?? []).isEmpty {
                Divider()
                BookmarkMenuItems(nodes: bookmarks.root.children ?? [], favicons: favicons) { url in
                    window?.openFromMenu(url)
                }
            }
        }

        CommandGroup(before: .windowList) {
            Button("Search Tabs…") { window?.isSearchingTabs = true }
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
