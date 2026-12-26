import Foundation

/// Downloads site icons without leaving a trace: no cookies are sent or kept, and nothing is
/// cached on disk. Private windows use it too, so it must never share the app's own session.
enum SiteIconLoader {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        return URLSession(configuration: configuration)
    }()

    /// The largest icon worth having. The rest of a longer answer is never read.
    static let sizeLimit = 256_000

    static func data(at url: URL) async -> Data? {
        guard let scheme = url.scheme?.lowercased(), ["http", "https", "data"].contains(scheme) else { return nil }
        var data = Data()
        if scheme == "data" {
            // Part of the page, so it is here already.
            guard url.absoluteString.utf8.count < sizeLimit * 2,
                  let (content, _) = try? await session.data(from: url) else { return nil }
            data = content
        } else {
            var request = URLRequest(url: url)
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            guard let (bytes, response) = try? await session.bytes(for: request, delegate: SameSiteRedirects(url: url)),
                  (response as? HTTPURLResponse)?.statusCode ?? 200 < 300,
                  response.expectedContentLength < sizeLimit else { return nil }
            do {
                for try await byte in bytes {
                    data.append(byte)
                    if data.count >= sizeLimit { return nil }
                }
            } catch { return nil }
        }
        return data.count < sizeLimit && SiteIcon.isImage(data) ? data : nil
    }

    /// Keeps an icon's request from being sent on to another site, which the block lists may stop.
    private final class SameSiteRedirects: NSObject, URLSessionTaskDelegate {
        private let url: URL
        init(url: URL) { self.url = url }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            request.url?.isSameSite(as: url) == true ? request : nil
        }
    }
}

/// Site icons, kept per host so history and bookmarks can show them without the page open.
@MainActor
final class FaviconStore: ObservableObject {

    static let shared = FaviconStore()

    /// Image data (PNG, ICO …) by host.
    @Published private(set) var icons: [String: Data]

    /// The same sites, the one visited longest ago first.
    private var order: [String]

    private let file: JSONFileStore<SavedIcons>
    static let limit = 1_000

    init(folder: URL? = nil) {
        file = JSONFileStore(name: "Favicons", folder: folder)
        let saved = file.load()?.icons ?? []
        icons = Dictionary(saved.map { ($0.site, $0.data) }, uniquingKeysWith: { $1 })
        order = saved.map(\.site)
    }

    private var saved: SavedIcons {
        SavedIcons(icons: order.compactMap { site in icons[site].map { SavedIcon(site: site, data: $0) } })
    }

    func iconData(for url: URL?) -> Data? {
        guard let host = Self.key(for: url) else { return nil }
        return icons[host]
    }

    /// Icons are kept per site, so `www.apple.com` and `apple.com` share one.
    private static func key(for url: URL?) -> String? {
        url?.host.map(BrowserSettings.siteKey)
    }

    /// Keeps a page's icon, replacing the one saved for its site when it has changed.
    func save(_ data: Data, forPageAt pageURL: URL) {
        guard let host = Self.key(for: pageURL) else { return }
        if order.last != host {
            order.removeAll { $0 == host }
            order.append(host)
        }
        // The new order alone isn't worth writing the file for.
        guard icons[host] != data else { return }
        var icons = icons
        icons[host] = data
        while order.count > Self.limit { icons[order.removeFirst()] = nil }
        self.icons = icons
        file.save(saved)
    }

    /// Forgets the icons of sites that none of the given pages belong to.
    func prune(keeping pages: some Sequence<URL>) {
        let kept = Set(pages.lazy.compactMap(Self.key))
        let left = icons.filter { kept.contains($0.key) }
        guard left.count != icons.count else { return }
        icons = left
        order.removeAll { left[$0] == nil }
        file.saveNow(saved)
    }

    /// Forgets every icon except those of the given pages, which are still bookmarked.
    func removeAll(exceptFor pages: [URL] = []) {
        let kept = Set(pages.compactMap(Self.key))
        icons = icons.filter { kept.contains($0.key) }
        order.removeAll { !kept.contains($0) }
        file.removeDamagedCopies()
        file.saveNow(saved)
    }
}

private struct SavedIcon: Codable, Sendable {
    let site: String
    let data: Data
}

/// The icons as they are on disk, in order. Before 0.7.1 they were saved without one.
private struct SavedIcons: Codable, Sendable {
    var icons: [SavedIcon]

    init(icons: [SavedIcon]) { self.icons = icons }

    init(from decoder: Decoder) throws {
        if let list = try? decoder.singleValueContainer().decode([SavedIcon].self) {
            icons = list
        } else {
            let old = try decoder.singleValueContainer().decode([String: Data].self)
            icons = old.map { SavedIcon(site: $0.key, data: $0.value) }.sorted { $0.site < $1.site }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(icons)
    }
}
