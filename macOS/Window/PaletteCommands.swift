import AppKit
import SwiftUI

/// What the command palette offers in a window, given what the window shows.
extension BrowserWindowState {

    var paletteCommands: [PaletteCommand] {
        var list: [PaletteCommand] = []
        func add(_ title: String, _ symbol: String, _ shortcut: String = "", _ keywords: String = "",
                 when isAvailable: Bool = true, _ action: @escaping @MainActor () -> Void) {
            guard isAvailable else { return }
            list.append(PaletteCommand(title: title, symbol: symbol, keywords: keywords, shortcut: shortcut, action: action))
        }
        let tab = selectedTab, showsPage = isShowingWebPage

        // What people do most comes first; the empty palette lists them in this order.
        add("New Tab", "plus", "⌘T") { self.newTab() }
        add("New Private Window", "hand.raised", "⇧⌘N", "incognito secret") {
            WindowOpener.shared.openPrivateWindow()
        }
        add(tab?.reader.isActive == true ? "Close Reader Mode" : "Open Reader Mode", "doc.plaintext", "⇧⌘R",
            "toggle article read text", when: showsPage) { self.toggleReader() }
        add("Open Split View", "rectangle.split.2x1", "⇧⌘\\", "toggle side by side pane", when: tabs.split == nil) { self.toggleSplit() }
        add("Close Split View", "rectangle", "⇧⌘\\", "toggle side by side pane", when: tabs.split != nil) { self.toggleSplit() }
        add("Swap Panes", "arrow.left.arrow.right", "⌥⌘\\", "split view", when: tabs.split != nil) { self.tabs.swapSplit() }
        add(panel.isPinned ? "Unpin Side Panel" : "Pin Side Panel", "sidebar.left", "⌘\\", "toggle show hide sidebar") {
            self.panel.togglePinned()
        }

        if !isPrivate {
            for (index, workspace) in ([nil] + WorkspaceStore.shared.workspaces).enumerated() where workspace?.id != tabs.workspaceID {
                add("Switch to \(workspace?.name ?? Self.ownTabsName)", workspace?.symbol ?? Self.ownTabsSymbol,
                    index < 9 ? "⌃\(index + 1)" : "", "workspace go", when: workspace != nil || tabs.workspaceID != nil) {
                    self.open(workspace: workspace?.id)
                }
            }
            add("New Workspace…", "square.stack.3d.up", "", "create add group") { self.workspaceDraft = WorkspaceDraft() }
            if let id = tabs.workspaceID, let workspace = WorkspaceStore.shared[id] {
                add("Edit Workspace…", "pencil", "", "rename icon") { self.workspaceDraft = WorkspaceDraft(workspace) }
                add("Delete Workspace…", "trash", "", "remove") { self.confirmDelete(workspace) }
            }
        }

        add("Reload Page", "arrow.clockwise", "⌘R", "refresh", when: tab?.url != nil) { self.reload() }
        add("Reload Without Cache", "arrow.clockwise.circle", "⌥⌘R", "refresh hard force", when: tab?.url != nil) { self.reloadWithoutCache() }
        add("Stop Loading", "xmark", "⌘.", "cancel", when: tab?.isLoading == true) { self.stopLoading() }
        add(BookmarkStore.shared.isBookmarked(tab?.url) ? "Edit Bookmark…" : "Add Bookmark…", "star", "⌘D", "save favorite",
            when: canBookmarkCurrentPage) { self.bookmarkCurrentPage() }
        add("Copy Current Address", "link", "⇧⌘C", "url", when: tab?.displayURL != nil) { self.copyCurrentURL() }
        add("Find in Page…", "text.magnifyingglass", "⌘F", "search", when: showsPage) { self.findInPage() }
        add(tab?.isPinned == true ? "Unpin Tab" : "Pin Tab", "pin", when: tab != nil) {
            if let tab { self.tabs.setPinned(!tab.isPinned, tab) }
        }
        add(tab?.isMuted == true ? "Unmute Tab" : "Mute Tab", "speaker.slash", "", "sound audio",
            when: showsPage && tab?.canMute == true) { tab?.toggleMuted() }
        add("Reopen Last Closed Tab", "arrow.uturn.backward", "⇧⌘T", "undo restore",
            when: !tabs.closedTabs.items.isEmpty) { self.tabs.reopenLastClosed() }
        add("Search Tabs…", "square.on.square", "⇧⌘A") { self.overlay = .tabs }
        add("Show All History", "clock", "⌘Y") { self.show(.history) }
        add("Show All Bookmarks", "book", "⌥⌘B") { self.show(.bookmarks) }
        add("Import Bookmarks…", "square.and.arrow.down", "", "html safari chrome firefox file") { self.importBookmarks() }
        add("Export Bookmarks…", "square.and.arrow.up", "", "html backup file save",
            when: !(BookmarkStore.shared.root.children ?? []).isEmpty) { self.exportBookmarks() }
        add("Open Passwords", "key", "", "autofill passkey login sign in") { PasswordSettings.openPasswords() }
        add("Clear Browsing Data…", "eraser", "", "erase delete history cookies cache") { self.confirmClearData() }
        add("Print…", "printer", "⌘P", when: showsPage) { self.printPage() }
        add("View Page Source", "chevron.left.forwardslash.chevron.right", "⌥⌘U", "html developer", when: showsPage) { self.viewSource() }
        add("Show or Hide Web Inspector", "hammer", "⌥⌘I", "developer tools toggle",
            when: showsPage && tab?.webView.canToggleInspector == true) { self.toggleInspector() }
        add("New Window", "macwindow", "⌘N") { WindowOpener.shared.openWindow() }
        add("Settings…", "gearshape", "⌘,", "preferences options") { WindowOpener.shared.openSettings() }
        return list
    }

    /// What the workspace switcher calls the window's own tabs.
    static let ownTabsName = "Window Tabs", ownTabsSymbol = "macwindow"

    // MARK: - Confirmations

    func confirmClearData() {
        let alert = NSAlert()
        alert.messageText = "Clear browsing data?"
        alert.informativeText = "Clearing history also forgets recently closed tabs and saved site icons. Clearing everything removes cookies and website storage too, which signs you out of websites. Bookmarks, workspaces and settings are kept. It can't be undone."
            + CloudSync.shared.clearingNote
        for title in ["Clear History", "Clear Everything"] {
            let button = alert.addButton(withTitle: title)
            button.hasDestructiveAction = true
            // Return shouldn't erase anything.
            button.keyEquivalent = ""
        }
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        ask(alert) { response in
            switch response {
            case .alertFirstButtonReturn:
                BrowsingData.clearHistory(since: nil)
                self.show(notice: "History Cleared")
            case .alertSecondButtonReturn:
                Task {
                    await BrowsingData.eraseAll()
                    self.show(notice: "Browsing Data Cleared")
                }
            default: break
            }
        }
    }

    func confirmDelete(_ workspace: Workspace) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(workspace.name)”?"
        alert.informativeText = "Its tabs close with it. Bookmarks and history are kept."
        let delete = alert.addButton(withTitle: "Delete")
        delete.hasDestructiveAction = true
        delete.keyEquivalent = ""
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        ask(alert) { if $0 == .alertFirstButtonReturn { self.delete(workspace) } }
    }

    private func delete(_ workspace: Workspace) {
        let wasOnScreen = tabs.workspaceID == workspace.id
        guard let removed = WorkspaceStore.shared.remove(workspace.id) else { return }
        show(notice: "“\(removed.workspace.name)” Deleted") { [weak self] in
            WorkspaceStore.shared.restore(removed.workspace, at: removed.index)
            if wasOnScreen { self?.open(workspace: removed.workspace.id) }
        }
    }

    private func ask(_ alert: NSAlert, then act: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { act(response) } }
    }
}
