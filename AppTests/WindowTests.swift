import AppKit
import XCTest
@testable import Capri

/// Tries the real app: its windows, its panel and the commands that need them.
@MainActor
final class WindowTests: CapriTestCase {

    private func browserWindows() -> [NSWindow] {
        NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.fullSizeContentView) && $0.contentView != nil }
    }

    func testTheAppOpensWindowsOfEveryKind() async throws {
        await wait("the first window") { !self.browserWindows().isEmpty }
        let first = try XCTUnwrap(browserWindows().first)
        // The panel is open over an empty tab, with the window's own buttons in it.
        let close = try XCTUnwrap(first.standardWindowButton(.closeButton))
        await wait("the window buttons") { !close.isHidden && close.alphaValue == 1 }

        // The way links from other apps and "Open in Private Window" get there.
        let before = browserWindows()
        WindowOpener.shared.openPrivateWindow(for: URL(string: "about:blank#opened"))
        await wait("a private window") { self.browserWindows().count == before.count + 1 }
        XCTAssertNil(BrowserWindowState.nextPrivateURL, "The window took the link")
        let opened = browserWindows().filter { !before.contains($0) }
        opened.forEach { $0.performClose(nil) }
        await wait("it to close") { self.browserWindows().count == before.count }

        WindowOpener.shared.openWindow()
        await wait("a second window") { self.browserWindows().count == before.count + 1 }
        browserWindows().filter { !before.contains($0) }.forEach { $0.close() }

        let others = NSApp.windows.filter(\.isVisible)
        WindowOpener.shared.openSettings()
        await wait("the settings") { NSApp.windows.contains { $0.isVisible && !others.contains($0) } }
        NSApp.windows.filter { $0.isVisible && !others.contains($0) }.forEach { $0.close() }
    }

    func testTheAppUsesNoneOfTheUsersFiles() {
        XCTAssertTrue(StorageLocation.folder.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        XCTAssertFalse(BrowsingData.websiteData.isPersistent)
    }

    func testAWindowCanObjectToClosing() {
        final class Delegate: NSObject, NSWindowDelegate {
            var allows = true, resized = 0
            func windowShouldClose(_ sender: NSWindow) -> Bool { allows }
            func windowDidResize(_ notification: Notification) { resized += 1 }
        }
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 200, height: 200), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        let original = Delegate()
        window.delegate = original
        var mayClose = false
        let guarding = WindowCloseGuard(window) { mayClose }
        XCTAssertFalse(guarding.windowShouldClose(window))
        mayClose = true
        XCTAssertTrue(guarding.windowShouldClose(window))
        original.allows = false
        XCTAssertFalse(guarding.windowShouldClose(window), "The first delegate still has its say")
        window.setContentSize(NSSize(width: 300, height: 300))
        XCTAssertGreaterThan(original.resized, 0, "Everything else still reaches it")
    }

    func testWindowCommands() {
        let state = BrowserWindowState(isPrivate: true)
        state.newTab()
        XCTAssertEqual(state.tabs.tabs.count, 2)
        XCTAssertTrue(state.panel.isVisible, "A new tab shows the address field")
        state.toggleSplit()
        XCTAssertNotNil(state.tabs.split)
        state.toggleSplit()
        XCTAssertNil(state.tabs.split)
        state.show(.history)
        XCTAssertEqual(state.selectedTab?.internalPage, .history)
        state.show(.bookmarks)
        state.show(.history)
        XCTAssertEqual(state.tabs.tabs.filter { $0.internalPage == .history }.count, 1, "One History page is enough")
        let titles = Set(state.paletteCommands.map(\.title))
        XCTAssertTrue(titles.isSuperset(of: ["New Tab", "New Private Window", "Settings…"]))
        XCTAssertFalse(titles.contains("New Workspace…"), "Private windows have none")
        XCTAssertTrue(state.mayCloseWindow())
        state.tabs.closeAll()
    }

    func testBookmarkDrafts() {
        let url = URL(string: "https://example.com/a")!
        BookmarkStore.shared.addBookmark(title: "A", url: url)
        defer { BookmarkStore.shared.delete(Set(BookmarkStore.shared.allBookmarks.map(\.id))) }
        var draft = BookmarkDraft.forPage(url: URL(string: "http://www.example.com/a#part")!, title: "Other")
        XCTAssertNotNil(draft.existingID)
        XCTAssertEqual(draft.url, url, "The saved address stays")
        draft.address = "how to bake bread"
        XCTAssertNil(draft.url, "A search is no bookmark")
        draft.address = "example.org"
        XCTAssertEqual(draft.url, URL(string: "https://example.org"))
    }
}
