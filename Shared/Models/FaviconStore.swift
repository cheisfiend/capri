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

    static func data(at url: URL) async -> Data? {
        guard ["http", "https", "data"].contains(url.scheme?.lowercased()) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
              data.count < 256_000, SiteIcon.isImage(data) else { return nil }
        return data
    }
}

/// Site icons, kept per host so history and bookmarks can show them without the page open.
@MainActor
final class FaviconStore: ObservableObject {

    static let shared = FaviconStore()

    /// Image data (PNG, ICO …) by host.
    @Published private(set) var icons: [String: Data]

    private let file: JSONFileStore<[String: Data]>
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
        url?.host.map(BrowserSettings.siteKey)
    }

    /// Keeps a page's icon, replacing the one saved for its site when it has changed.
    func save(_ data: Data, forPageAt pageURL: URL) {
        guard let host = Self.key(for: pageURL), icons[host] != data else { return }
        icons[host] = data
        if icons.count > limit, let extra = icons.keys.first(where: { $0 != host }) {
            icons[extra] = nil
        }
        file.save(icons)
    }

    /// Forgets every icon except those of the given pages, which are still bookmarked.
    func removeAll(exceptFor pages: [URL] = []) {
        let kept = Set(pages.compactMap(Self.key))
        icons = icons.filter { kept.contains($0.key) }
        file.removeDamagedCopies()
        file.saveNow(icons)
    }
}
