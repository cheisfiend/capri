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
    @Published private(set) var entries: [HistoryEntry]

    /// Oldest visits are dropped past this many.
    static let limit = 20_000
    private let file: JSONFileStore<[HistoryEntry]>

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

    func search(_ text: String) -> [HistoryEntry] {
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
        file.saveNow(entries)
    }

    private func persist() { file.save(entries) }

    /// Writes a change that is still waiting to be saved.
    func flush() { file.flush() }
}

/// Site icons, kept per host so history and bookmarks can show them without the page open.
@MainActor
final class FaviconStore: ObservableObject {

    static let shared = FaviconStore()

    /// Image data (PNG, ICO …) by host.
    @Published private(set) var icons: [String: Data]

    private let file: JSONFileStore<[String: Data]>
    private var inFlight: Set<String> = []
    private let limit = 1_000

    init(folder: URL? = nil) {
        file = JSONFileStore(name: "Favicons", folder: folder)
        icons = file.load() ?? [:]
    }

    func iconData(for url: URL?) -> Data? {
        guard let host = Self.key(for: url) else { return nil }
        return icons[host]
    }

    /// Icons are kept per site, so `www.apple.com` and `apple.com` share one.
    private static func key(for url: URL?) -> String? {
        guard var host = url?.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    /// Downloads a page's icon, unless one is already saved for its host.
    func fetchIcon(at iconURL: URL, forPageAt pageURL: URL, replacing: Bool = false) {
        guard let host = Self.key(for: pageURL), !inFlight.contains(host) else { return }
        guard replacing || icons[host] == nil else { return }
        inFlight.insert(host)
        Task {
            defer { inFlight.remove(host) }
            var request = URLRequest(url: iconURL, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 10)
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
                  !data.isEmpty, data.count < 256_000 else { return }
            icons[host] = data
            if icons.count > limit, let extra = icons.keys.first(where: { $0 != host }) {
                icons[extra] = nil
            }
            file.save(icons)
        }
    }

    func removeAll() {
        icons = [:]
        file.saveNow(icons)
    }
}
