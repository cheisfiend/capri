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

    /// Forgets the icons of sites that none of the given pages belong to.
    func prune(keeping pages: some Sequence<URL>) {
        let kept = Set(pages.lazy.compactMap(Self.key))
        let left = icons.filter { kept.contains($0.key) }
        guard left.count != icons.count else { return }
        icons = left
        file.saveNow(icons)
    }

    /// Forgets every icon except those of the given pages, which are still bookmarked.
    func removeAll(exceptFor pages: [URL] = []) {
        let kept = Set(pages.compactMap(Self.key))
        icons = icons.filter { kept.contains($0.key) }
        file.removeDamagedCopies()
        file.saveNow(icons)
    }
}
