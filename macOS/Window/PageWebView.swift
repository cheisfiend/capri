import AppKit
import WebKit

/// The web view of every tab on macOS. Changes WebKit's context menu to use Capri's tabs,
/// private windows, search engine and downloads.
final class PageWebView: WKWebView {

    /// Opens a link in a new private window. Set once by the app.
    static var openPrivately: ((URL) -> Void)?

    private var tab: BrowserTab? { uiDelegate as? BrowserTab }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        guard let tab, let store = tab.store else { return }
        let clicked = tab.clickedElement
        tab.clickedElement = ClickedElement()

        if let link = clicked.link, link.isWebLink {
            menu.replace("OpenLinkInNewWindow", with: [
                MenuAction("Open Link in New Tab") { store.newTab(url: link, select: false) },
                MenuAction("Open Link in Private Window") { Self.openPrivately?(link) },
            ])
        }
        if let link = clicked.link {
            menu.replace("DownloadLinkedFile", with: [
                MenuAction("Download Linked File") { [weak tab] in tab?.download(link) },
            ])
        }
        if let image = clicked.image {
            menu.replace("OpenImageInNewWindow", with: !image.isWebLink ? [] : [
                MenuAction("Open Image in New Tab") { store.newTab(url: image, select: false) },
            ])
            menu.replace("DownloadImage", with: [
                MenuAction("Save Image to Downloads") { [weak tab] in tab?.download(image) },
                MenuAction("Save Image As…") { [weak self, weak tab] in
                    tab?.download(image) { await self?.chooseDestination(named: $0) }
                },
            ])
        }
        if !clicked.selection.isEmpty, let url = SettingsStore.shared.values.searchURL(for: clicked.selection) {
            let engine = SettingsStore.shared.values.searchEngine.title
            menu.replace("SearchWeb", with: [
                MenuAction("Search with \(engine)") { store.newTab(url: url) },
            ])
        }
    }

    private func chooseDestination(named name: String) async -> URL? {
        guard let window else { return nil }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
    }
}

private extension URL {
    var isWebLink: Bool { scheme == "http" || scheme == "https" }
}

private extension NSMenu {
    /// Puts items in place of one of WebKit's, found by its identifier rather than its title,
    /// which is translated.
    func replace(_ name: String, with items: [NSMenuItem]) {
        guard let index = self.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifier\(name)" }) else { return }
        removeItem(at: index)
        for item in items.reversed() { insertItem(item, at: index) }
    }
}

/// A menu item that runs a closure.
private final class MenuAction: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(perform(_:)), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("Not used from a nib") }

    @objc private func perform(_ sender: Any?) { run() }
}
