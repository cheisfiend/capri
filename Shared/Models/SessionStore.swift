import Foundation

/// A tab as saved for the next launch: just its address and title.
struct SavedTab: Codable, Equatable, Sendable {
    var url: URL?
    var title: String = ""
    /// Set when the tab shows one of Capri's own pages.
    var page: InternalPage?
    var isPinned = false
}

extension SavedTab {
    // Sessions saved before 0.4 have no pinned tabs.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decodeIfPresent(URL.self, forKey: .url)
        title = try c.decode(String.self, forKey: .title)
        page = try c.decodeIfPresent(InternalPage.self, forKey: .page)
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
    }
}

/// A window's tabs as saved for the next launch.
struct SavedWindow: Codable, Equatable, Sendable {
    var tabs: [SavedTab]
    /// The selected tab, or a negative number to open a new one beside pinned tabs.
    var selectedIndex: Int
    /// The window's place on screen, in a form the platform understands.
    var frame: String?
    /// The workspace the window showed instead of its own tabs.
    var workspace: Workspace.ID?

    /// Only the pinned tabs, or nil when there are none.
    var pinnedOnly: SavedWindow? {
        let pinned = tabs.filter(\.isPinned)
        return pinned.isEmpty ? nil : SavedWindow(tabs: pinned, selectedIndex: -1, frame: frame)
    }
}

/// Remembers the open windows and tabs, so the next launch can bring them back.
///
/// Only normal windows are ever registered, so private tabs never reach the disk. Only pinned
/// tabs are kept while reopening is turned off, and nothing while history is cleared on quit.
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
        waiting = kept(file.load() ?? [])
    }

    /// The part of a session the settings allow keeping.
    private func kept(_ windows: [SavedWindow]) -> [SavedWindow] {
        if settings.values.clearHistoryOnQuit { return [] }
        if settings.values.restoreSession { return windows }
        // One window with everything that was pinned, whichever window it was in.
        guard var merged = windows.lazy.compactMap(\.pinnedOnly).first else { return [] }
        merged.tabs = windows.flatMap(\.tabs).filter(\.isPinned)
        return [merged]
    }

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

    /// Stops including a window the user closed. Pinned tabs of the last window come back in
    /// the next one.
    func unregister(_ window: AnyObject) {
        if windows.count == 1, let last = windows.first, last.id == ObjectIdentifier(window),
           let pinned = last.snapshot()?.pinnedOnly, !settings.values.clearHistoryOnQuit {
            waiting.append(pinned)
        }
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
        // Windows still waiting to come back belong to the session too.
        let session = kept(windows.compactMap { $0.snapshot() } + waiting)
        if session.isEmpty { erase() } else { file.saveNow(session) }
    }

    private func erase() {
        waiting = []
        file.removeDamagedCopies()
        file.delete()
    }
}
