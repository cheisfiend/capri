import Foundation

/// One visit to a page.
struct HistoryEntry: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var url: URL
    var title: String
    var visitedAt: Date

    var displayTitle: String {
        title.isEmpty ? AddressResolver.displayString(for: url) : title
    }
}

/// Every page visited outside private windows, newest first, saved between launches.
@MainActor
final class HistoryStore: ObservableObject {

    static let shared = HistoryStore()

    /// Newest first.
    @Published private(set) var entries: [HistoryEntry] { didSet { revision += 1 } }
    /// Goes up with every change, which is quicker to compare than the entries.
    private(set) var revision = 0

    /// Oldest visits are dropped past this many.
    static let limit = 20_000
    private let file: JSONFileStore<[HistoryEntry]>
    /// Whether the saved file was there and could be read.
    var wasLoaded: Bool { file.wasLoaded }

    init(folder: URL? = nil) {
        file = JSONFileStore(name: "History", folder: folder)
        entries = file.load() ?? []
    }

    // MARK: Recording

    /// Records a finished page load and returns the visit's id, so the title can be filled in later.
    /// Reloading the page that was just visited updates that visit instead of adding another.
    @discardableResult
    func recordVisit(url: URL, title: String) -> HistoryEntry.ID {
        if let first = entries.first, first.url == url {
            entries[0].visitedAt = .now
            if !title.isEmpty { entries[0].title = title }
            persist()
            return first.id
        }
        let entry = HistoryEntry(url: url, title: title, visitedAt: .now)
        entries.insert(entry, at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        persist()
        return entry.id
    }

    func updateTitle(_ title: String, for id: HistoryEntry.ID) {
        guard !title.isEmpty, let index = entries.firstIndex(where: { $0.id == id }),
              entries[index].title != title else { return }
        entries[index].title = title
        persist()
    }

    // MARK: Reading

    /// The most recent pages, one entry per address.
    func recentPages(limit: Int) -> [HistoryEntry] {
        var seen = Set<URL>()
        var result: [HistoryEntry] = []
        for entry in entries where seen.insert(entry.url).inserted {
            result.append(entry)
            if result.count == limit { break }
        }
        return result
    }

    func search(_ text: String) -> [HistoryEntry] { Self.search(text, in: entries) }

    nonisolated static func search(_ text: String, in entries: [HistoryEntry]) -> [HistoryEntry] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return entries }
        return entries.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.url.absoluteString.localizedCaseInsensitiveContains(query)
        }
    }

    // MARK: Removing

    func remove(_ ids: Set<HistoryEntry.ID>) {
        entries.removeAll { ids.contains($0.id) }
        persist()
    }

    /// Removes visits made since the given date, or all of them when it is nil.
    func clear(since date: Date?) {
        if let date {
            entries.removeAll { $0.visitedAt >= date }
        } else {
            entries.removeAll()
        }
        if date == nil { file.removeDamagedCopies() }
        file.saveNow(entries)
    }

    /// Adds, changes and removes visits that came from another device.
    func merge(_ visits: [HistoryEntry], removing removed: Set<HistoryEntry.ID>) {
        let replaced = removed.union(visits.map(\.id))
        guard !replaced.isEmpty else { return }
        entries.removeAll { replaced.contains($0.id) }
        entries = Array((entries + visits).sorted { $0.visitedAt > $1.visitedAt }.prefix(Self.limit))
        persist()
    }

    private func persist() { file.save(entries) }

    /// Writes a change that is still waiting to be saved.
    func flush() { file.flush() }
}
