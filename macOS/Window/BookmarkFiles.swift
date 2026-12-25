import AppKit
import UniformTypeIdentifiers

/// Importing bookmarks from another browser's file and exporting them for one.
extension BrowserWindowState {

    func importBookmarks() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.html]
        panel.message = "Choose a bookmarks file exported from Safari, Chrome, Firefox or another browser."
        panel.prompt = "Import"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in await self.importBookmarks(from: url) }
        }
    }

    private func importBookmarks(from url: URL) async {
        let imported = await Task.detached { (try? Data(contentsOf: url)).flatMap(BookmarkHTML.read) }.value
        guard let imported, !imported.nodes.isEmpty else {
            tell("Capri couldn't import “\(url.lastPathComponent)”.",
                 imported == nil ? "It isn't a bookmarks file. Export your bookmarks from the other browser as HTML and choose that file."
                    : "It has no bookmarks to web pages in it.")
            return
        }
        BookmarkStore.shared.addImported(imported.nodes, folderTitle: "Imported Bookmarks")
        show(.bookmarks)
        let count = imported.bookmarkCount
        show(notice: "\(count) \(count == 1 ? "Bookmark" : "Bookmarks") Imported")
        if imported.skippedCount > 0 {
            tell("Some bookmarks were left out.",
                 "\(imported.skippedCount) of them \(imported.skippedCount == 1 ? "isn't a web address" : "aren't web addresses"), such as a script saved as a bookmark.")
        }
    }

    func exportBookmarks() {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "Capri Bookmarks"
        panel.message = "Other browsers can import this file."
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                do {
                    try Data(BookmarkHTML.export(BookmarkStore.shared.root).utf8).write(to: url, options: .atomic)
                    self.show(notice: "Bookmarks Exported")
                } catch {
                    self.tell("The bookmarks couldn't be exported.", error.localizedDescription)
                }
            }
        }
    }

    private func tell(_ title: String, _ detail: String) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.beginSheetModal(for: window)
    }
}
