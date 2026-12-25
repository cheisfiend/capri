import Foundation

extension CloudSync.Status {
    /// One line about how sync is going, for Settings.
    var text: String {
        switch self {
        case .unavailable: "Not available in this build"
        case .off: "Off"
        case .syncing: "Syncing…"
        case .upToDate(let date): "Up to date as of \(date.formatted(date: .omitted, time: .shortened))"
        case .problem(let message): message
        }
    }

    static let explanation = "Keeps bookmarks, history, workspaces and most settings the same on your devices, through your own iCloud account. What they hold is encrypted. Passwords, cookies, downloads, private windows and what you allow websites to do never sync."
    static let unavailableExplanation = "iCloud needs a copy of Capri that is signed with an Apple developer account, and this one isn't. Everything stays on this device."
}
