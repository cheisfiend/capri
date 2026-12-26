import AppKit

/// Opens links that belong to other apps, such as `mailto:` or `zoommtg:`.
///
/// Email and phone links the user clicked open right away. Anything else is confirmed first,
/// since a page could otherwise start other apps on its own.
@MainActor
final class ExternalLinkOpener {

    private static let trustedSchemes: Set<String> = ["mailto", "tel", "sms", "facetime", "facetime-audio"]
    private var isAsking = false

    func open(_ url: URL, from source: ExternalLinkSource, in window: NSWindow?) {
        guard !isAsking, let scheme = url.scheme?.lowercased(),
              let app = NSWorkspace.shared.urlForApplication(toOpen: url),
              app != Bundle.main.bundleURL else { return }

        let host: String?
        switch source {
        case .user:
            NSWorkspace.shared.open(url)
            return
        case .page(let site, let isClick):
            if isClick && Self.trustedSchemes.contains(scheme) {
                NSWorkspace.shared.open(url)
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
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                self?.isAsking = false
                if response == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
            }
        }
    }
}
