import Foundation

/// A tab as saved for the next launch: just its address and title.
struct SavedTab: Codable, Equatable, Sendable {
    var url: URL?
    var title: String = ""
    /// Set when the tab shows one of Capri's own pages.
    var page: InternalPage?
}

/// A window's tabs as saved for the next launch.
struct SavedWindow: Codable, Equatable, Sendable {
    var tabs: [SavedTab]
    var selectedIndex: Int
    /// The window's place on screen, in a form the platform understands.
    var frame: String?
}

/// Remembers the open windows and tabs, so the next launch can bring them back.
///
/// Only normal windows are ever registered, so private tabs never reach the disk. Nothing is
/// kept while reopening is turned off, or while history is cleared on quit.
@MainActor
final class SessionStore {

    static let shared = SessionStore()

    private let file: JSONFileStore<[SavedWindow]>
    private let settings: SettingsStore
    /// Windows from the last session that haven't been reopened yet.
    private var waiting: [SavedWindow] = []
    private var windows: [(id: ObjectIdentifier, snapshot: () -> SavedWindow?)] = []
    private var saveTask: Task<Void, Never>?

    init(folder: URL? = nil, settings: SettingsStore? = nil) {
        file = JSONFileStore(name: "Session", folder: folder)
        self.settings = settings ?? .shared
        if isEnabled { waiting = file.load() ?? [] }
    }

    private var isEnabled: Bool { settings.values.restoreSession && !settings.values.clearHistoryOnQuit }

    // MARK: Reopening

    var hasWaitingWindows: Bool { !waiting.isEmpty }

    /// The next window to bring back, if any. Each is handed out once.
    func takeNextWindow() -> SavedWindow? {
        waiting.isEmpty ? nil : waiting.removeFirst()
    }

    // MARK: Saving

    /// Starts including a window. `snapshot` returns nil when it has nothing worth reopening.
    func register(_ window: AnyObject, snapshot: @escaping () -> SavedWindow?) {
        windows.append((ObjectIdentifier(window), snapshot))
    }

    /// Puts a window first, so the one in front now is in front next time too.
    func moveToFront(_ window: AnyObject) {
        guard let index = windows.firstIndex(where: { $0.id == ObjectIdentifier(window) }), index > 0 else { return }
        windows.insert(windows.remove(at: index), at: 0)
        setNeedsSave()
    }

    /// Stops including a window the user closed.
    func unregister(_ window: AnyObject) {
        windows.removeAll { $0.id == ObjectIdentifier(window) }
        setNeedsSave()
    }

    /// Saves shortly, after the changes that come together have settled.
    func setNeedsSave() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Saves right away, e.g. when the app is about to quit.
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard isEnabled else { return erase() }
        // Windows still waiting to come back belong to the session too.
        file.saveNow(windows.compactMap { $0.snapshot() } + waiting)
    }

    private func erase() {
        waiting = []
        file.removeDamagedCopies()
        file.delete()
    }
}
