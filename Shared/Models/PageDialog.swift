import Foundation

/// A dialog a page opened with `alert()`, `confirm()` or `prompt()`. The page's scripts wait
/// until it is answered, so it must always be answered once.
@MainActor
final class PageDialog: Identifiable {
    enum Kind: Equatable {
        case alert, confirm
        case prompt(defaultText: String)
    }

    let id = UUID()
    let kind: Kind
    let message: String
    /// The site that opened it, without `www.`. A frame's own site when a frame did.
    let host: String
    /// Whether the page has opened dialogs before, so the user can be offered a way out.
    let isRepeated: Bool
    private var handler: ((_ accepted: Bool, _ text: String) -> Void)?

    init(kind: Kind, message: String, host: String, isRepeated: Bool,
         handler: @escaping (_ accepted: Bool, _ text: String) -> Void) {
        self.kind = kind
        self.message = message
        self.host = BrowserSettings.siteKey(host)
        self.isRepeated = isRepeated
        self.handler = handler
    }

    /// Answers the page; later calls do nothing.
    func answer(_ accepted: Bool, text: String = "") {
        guard let handler else { return }
        self.handler = nil
        handler(accepted, text)
    }
}
