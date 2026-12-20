import Foundation

/// Pages Capri draws itself instead of loading from the web, opened in a tab like any page.
enum InternalPage: String, Codable, CaseIterable, Sendable {
    case history
    case bookmarks

    var title: String {
        switch self {
        case .history: "History"
        case .bookmarks: "Bookmarks"
        }
    }

    /// What the address field shows for the page; typing it opens the page.
    var address: String { "capri://\(rawValue)" }

    var symbolName: String {
        switch self {
        case .history: "clock"
        case .bookmarks: "book"
        }
    }

    init?(address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.hasPrefix("capri://") else { return nil }
        let name = trimmed.dropFirst("capri://".count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.init(rawValue: name)
    }
}
