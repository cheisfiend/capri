import Combine
import Foundation

/// The requests stopped on the page a tab is showing. Kept apart from the tab, so a page with
/// many blocked requests doesn't redraw the side panel for each one.
@MainActor
final class BlockedRequests: ObservableObject {

    @Published private(set) var trackers = 0
    @Published private(set) var ads = 0

    /// Pages may try the same address again and again, and both lists can stop it.
    private var seen: Set<URL> = []
    private let limit = 5_000

    var total: Int { trackers + ads }

    func add(_ url: URL, kind: ContentBlockers.Kind) {
        guard seen.count < limit, seen.insert(url).inserted else { return }
        switch kind {
        case .trackers: trackers += 1
        case .ads: ads += 1
        }
    }

    func reset() {
        seen.removeAll()
        if total > 0 { (trackers, ads) = (0, 0) }
    }

    /// Such as "12 trackers and 1 ad blocked on this page."
    var summary: String {
        let parts = [(trackers, "tracker"), (ads, "ad")]
            .filter { $0.0 > 0 }
            .map { "\($0.0.formatted()) \($0.1)\($0.0 == 1 ? "" : "s")" }
        return parts.isEmpty ? "Nothing blocked on this page." : "\(parts.joined(separator: " and ")) blocked on this page."
    }
}
