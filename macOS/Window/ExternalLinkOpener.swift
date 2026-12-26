import AppKit

/// Opens links that belong to other apps, such as `mailto:` or `zoommtg:`.
///
/// Email and phone links the user clicked open right away. Anything else is confirmed first,
/// since a page could otherwise start other apps on its own.
@MainActor
final class ExternalLinkOpener {

    private static let trustedSchemes: Set<String> = ["mailto", "tel", "sms", "facetime", "facetime-audio"]
    private var isAsking = false

    /// What the opener needs from the system. Tests put their own in place.
    var appForURL: (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var ask: (NSAlert, NSWindow, @escaping @MainActor @Sendable (NSApplication.ModalResponse) -> Void) -> Void = { alert, window, answer in
        alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { answer(response) } }
    }

    func open(_ url: URL, from source: ExternalLinkSource, in window: NSWindow?) {
        guard !isAsking, let scheme = url.scheme?.lowercased(),
              let app = appForURL(url),
              app != Bundle.main.bundleURL else { return }

        let host: String?
        switch source {
        case .user:
            openURL(url)
            return
        case .page(let site, let isClick):
            if isClick && Self.trustedSchemes.contains(scheme) {
                openURL(url)
                return
            }
            host = site
        }

        let name = FileManager.default.displayName(atPath: app.path)
        let alert = NSAlert()
        alert.messageText = "Open this link in \(name)?"
        alert.informativeText = "\(host.map(BrowserSettings.siteKey) ?? "A page") wants to open another app."
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        guard let window else { return }
        isAsking = true
        ask(alert, window) { [weak self, openURL] response in
            self?.isAsking = false
            if response == .alertFirstButtonReturn { openURL(url) }
        }
    }
}
