import Foundation

/// A page the address field can suggest while the user types.
struct AddressSuggestion: Identifiable, Hashable, Sendable {
    enum Source: Hashable, Sendable {
        /// Already open; choosing it switches to that tab.
        case tab(UUID)
        case bookmark
        case history
        /// A web search for what was typed, when it could be an address or not.
        case search
    }

    let source: Source
    let title: String
    let url: URL

    var id: String {
        if case .tab(let id) = source { return id.uuidString }
        return url.absoluteString
    }
}

/// Every page that could be suggested, with what ranking needs worked out ahead of time.
///
/// The same page open in a tab, bookmarked and in the history is one candidate, which counts
/// as all three. Making the index is the slow part, so it happens once, when typing starts.
struct SuggestionIndex: Sendable {

    fileprivate struct Candidate: Sendable {
        var tab: UUID?
        var isBookmark = false
        var title: String
        var url: URL
        var visits = 0
        var lastVisit: Date?
        /// Bookmark tags, which match like words in the title.
        var tags = ""

        // Lowercase and without accents, for matching.
        var titleText = ""
        var address = ""
        var hostLength = 0
    }

    struct Tab: Sendable {
        let id: UUID
        let title: String
        let url: URL
    }

    fileprivate private(set) var candidates: [Candidate] = []

    /// With `mergesTabs` off, two tabs showing the same page stay separate.
    init(tabs: [Tab], bookmarks: [BookmarkNode], history: [HistoryEntry], mergesTabs: Bool = true) {
        var byPage: [String: Int] = [:]

        func candidate(for url: URL, title: String, _ change: (inout Candidate) -> Void) {
            let key = Self.pageKey(url)
            if mergesTabs, let index = byPage[key] {
                change(&candidates[index])
                if candidates[index].title.isEmpty { candidates[index].title = title }
            } else {
                var new = Candidate(title: title, url: url)
                change(&new)
                byPage[key] = candidates.count
                candidates.append(new)
            }
        }

        for tab in tabs { candidate(for: tab.url, title: tab.title) { $0.tab = $0.tab ?? tab.id } }
        for node in bookmarks {
            guard let url = node.url else { continue }
            candidate(for: url, title: node.title) {
                $0.isBookmark = true
                $0.tags = node.tags.joined(separator: " ")
            }
        }
        // Newest first, so the first visit seen has the latest title.
        for entry in history {
            candidate(for: entry.url, title: entry.title) {
                $0.visits += 1
                $0.lastVisit = max($0.lastVisit ?? .distantPast, entry.visitedAt)
            }
        }

        for index in candidates.indices {
            let candidate = candidates[index]
            candidates[index].titleText = Self.normalize(candidate.title + " " + candidate.tags)
            let address = Self.normalize(Self.pageKey(candidate.url))
            candidates[index].address = address
            candidates[index].hostLength = address.firstIndex(of: "/").map { address.distance(from: address.startIndex, to: $0) } ?? address.count
        }
    }

    /// The best matches for what was typed, best first. Every word has to match somewhere.
    func suggestions(for query: String, limit: Int = 6, now: Date = .now) -> [AddressSuggestion] {
        let words = Self.words(in: query)
        guard !words.isEmpty else { return [] }
        var matches: [(candidate: Candidate, score: Double)] = []
        for candidate in candidates {
            if let score = Self.score(candidate, words: words, now: now) { matches.append((candidate, score)) }
        }
        matches.sort { $0.score == $1.score ? $0.candidate.address < $1.candidate.address : $0.score > $1.score }
        return matches.prefix(limit).map { Self.suggestion(for: $0.candidate) }
    }

    private static func suggestion(for candidate: Candidate) -> AddressSuggestion {
        let source: AddressSuggestion.Source
        if let tab = candidate.tab {
            source = .tab(tab)
        } else {
            source = candidate.isBookmark ? .bookmark : .history
        }
        let title = candidate.title.isEmpty ? AddressResolver.displayString(for: candidate.url) : candidate.title
        return AddressSuggestion(source: source, title: title, url: candidate.url)
    }

    // MARK: - Ranking

    private static func score(_ candidate: Candidate, words: [String], now: Date) -> Double? {
        var match = 0.0
        for word in words {
            let best = max(addressScore(candidate, word), titleScore(candidate, word))
            guard best > 0 else { return nil }
            match += best
        }
        var score = match / Double(words.count)
        // Pages visited often and lately come first among equally good matches.
        score += min(30, 8 * log2(1 + Double(candidate.visits)))
        if let last = candidate.lastVisit {
            let days = max(0, now.timeIntervalSince(last)) / 86_400
            score += 20 * exp(-days / 14)
        }
        if candidate.isBookmark { score += 15 }
        if candidate.tab != nil { score += 10 }
        // A site's front page beats a page deep inside it.
        score -= min(10, Double(candidate.address.count - candidate.hostLength) / 8)
        return score
    }

    private static func addressScore(_ candidate: Candidate, _ word: String) -> Double {
        let address = candidate.address
        if address.hasPrefix(word) { return 100 }
        guard let range = address.range(of: word) else { return 0 }
        let isInHost = address.distance(from: address.startIndex, to: range.lowerBound) < candidate.hostLength
        let startsWord = !isWordCharacter(address[address.index(before: range.lowerBound)])
        return switch (isInHost, startsWord) {
        case (true, true): 65
        case (true, false): 30
        case (false, true): 35
        case (false, false): 12
        }
    }

    private static func titleScore(_ candidate: Candidate, _ word: String) -> Double {
        let title = candidate.titleText
        if title.hasPrefix(word) { return 75 }
        var isInside = false
        var start = title.startIndex
        while let range = title.range(of: word, range: start..<title.endIndex) {
            if !isWordCharacter(title[title.index(before: range.lowerBound)]) { return 60 }
            isInside = true
            start = title.index(after: range.lowerBound)
        }
        return isInside ? 18 : 0
    }

    private static func isWordCharacter(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    // MARK: - Text

    /// The words of a query. What people type before a host adds nothing, so it is left out.
    private static func words(in query: String) -> [String] {
        var text = normalize(query.trimmingCharacters(in: .whitespacesAndNewlines))
        for prefix in ["https://", "http://", "www."] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        return text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// The same for addresses that lead to the same page: `http://www.apple.com/` and `https://apple.com`.
    private static func pageKey(_ url: URL) -> String {
        var key = url.absoluteString
        if let end = key.range(of: "://") { key.removeSubrange(..<end.upperBound) }
        if let fragment = key.firstIndex(of: "#") { key.removeSubrange(fragment...) }
        if key.hasPrefix("www.") { key.removeFirst(4) }
        if key.hasSuffix("/") { key.removeLast() }
        return key
    }
}

/// What the address field shows while the user types: what Return does with the text, then the
/// pages that match, and which of them is selected.
@MainActor
final class AddressSuggester: ObservableObject {

    /// What was typed, while there is something to suggest for.
    @Published private(set) var query = ""
    @Published private(set) var suggestions: [AddressSuggestion] = []
    /// 0 is the text as typed; suggestions follow.
    @Published private(set) var selectedRow = 0

    private var index: Task<SuggestionIndex, Never>?
    private var search: Task<Void, Never>?

    var isActive: Bool { !query.isEmpty }

    /// The selected suggestion, or nil while the typed text itself is selected.
    var selected: AddressSuggestion? {
        suggestions.indices.contains(selectedRow - 1) ? suggestions[selectedRow - 1] : nil
    }

    /// Gathers what can be suggested, when the user starts editing. Without `history`, nothing
    /// is suggested from it, for private windows.
    func begin(tabs: [SuggestionIndex.Tab], bookmarks: [BookmarkNode], history: [HistoryEntry]) {
        end()
        index = Task.detached(priority: .userInitiated) {
            SuggestionIndex(tabs: tabs, bookmarks: bookmarks, history: history)
        }
    }

    func update(_ text: String) {
        query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        selectedRow = 0
        search?.cancel()
        guard isActive, let index else {
            suggestions = []
            return
        }
        let fallback = AddressResolver.couldBeFileName(query)
            ? SettingsStore.shared.values.searchURL(for: query).map { AddressSuggestion(source: .search, title: "Search for “\(query)”", url: $0) } : nil
        search = Task { [query] in
            let found = await Task.detached(priority: .userInitiated) {
                await index.value.suggestions(for: query)
            }.value
            guard !Task.isCancelled else { return }
            suggestions = (fallback.map { [$0] } ?? []) + found
        }
    }

    func moveSelection(by offset: Int) {
        guard isActive else { return }
        let rows = suggestions.count + 1
        selectedRow = (selectedRow + offset + rows) % rows
    }

    func end() {
        search?.cancel()
        index?.cancel()
        index = nil
        query = ""
        suggestions = []
        selectedRow = 0
    }
}
