import AppKit

/// Whether Capri is the default browser, and asking macOS to make it so.
@MainActor
final class DefaultBrowser: ObservableObject {
    @Published private(set) var isDefault = false

    func refresh() {
        guard let url = URL(string: "https://example.com"),
              let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return }
        isDefault = Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// macOS asks the user to confirm. If it can't, System Settings has the same choice.
    func makeDefault() async {
        do {
            try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http")
        } catch {
            let wasDeclined = (error as? CocoaError)?.code == .userCancelled
            if !wasDeclined, let settings = URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension") {
                NSWorkspace.shared.open(settings)
            }
        }
        refresh()
    }
}
