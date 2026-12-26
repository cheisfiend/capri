import Foundation

/// Trouble with Capri's own files that the user should hear about, once and quietly.
@MainActor
final class StorageProblems: ObservableObject {

    static let shared = StorageProblems()

    enum Problem: Equatable {
        /// A file couldn't be read. It was kept as `copy`, and `isRestored` tells whether a backup
        /// took its place.
        case damaged(name: String, copy: URL, isRestored: Bool)
        /// Something couldn't be saved, for example because the disk is full.
        case notSaved(name: String, reason: String)
    }

    /// The oldest problem nobody has dismissed yet.
    @Published private(set) var current: Problem?
    private var waiting: [Problem] = []
    /// Files whose last save failed, so a full disk is mentioned once and not at every change.
    private var failing: Set<String> = []

    func report(_ problem: Problem) {
        switch problem {
        case .damaged(let name, _, _):
            // Icons come back by themselves.
            guard name != "Favicons", name != "Sync" else { return }
        case .notSaved(let name, _):
            guard failing.insert(name).inserted else { return }
        }
        if current == nil { current = problem } else { waiting.append(problem) }
    }

    func saved(_ name: String) { failing.remove(name) }

    func dismiss() { current = waiting.isEmpty ? nil : waiting.removeFirst() }
}

extension StorageProblems.Problem {
    /// The folder or file to show in the Finder, if there is one.
    var file: URL? {
        if case .damaged(_, let copy, _) = self { return copy }
        return nil
    }

    var message: String {
        switch self {
        case .damaged(let name, _, true):
            "Capri couldn't read \(Self.title(name)), and went back to the copy from an earlier start. The damaged file was kept."
        case .damaged(let name, _, false):
            "Capri couldn't read \(Self.title(name)), and started over. The damaged file was kept."
        case .notSaved(let name, let reason):
            "Capri couldn't save \(Self.title(name)). \(reason)"
        }
    }

    private static func title(_ name: String) -> String {
        switch name {
        case "Bookmarks": "your bookmarks"
        case "History": "your history"
        case "Settings": "your settings"
        case "Workspaces": "your workspaces"
        case "Session": "the tabs from last time"
        default: "one of its files"
        }
    }
}
