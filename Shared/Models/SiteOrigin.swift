import Foundation
import WebKit

/// A website as the web tells them apart: by scheme, host and port. A page on another port of the
/// same machine is another site, and so is one that isn't encrypted.
struct SiteOrigin: Hashable, Sendable {
    let scheme: String
    let host: String
    /// Nil when it is the usual one for the scheme.
    let port: Int?

    init?(scheme: String, host: String, port: Int?) {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !host.isEmpty else { return nil }
        self.scheme = scheme.lowercased()
        self.host = host
        let usual = ["https": 443, "http": 80][self.scheme]
        self.port = port == 0 || port == usual ? nil : port
    }

    init?(_ url: URL?) {
        guard let url, let scheme = url.scheme, let host = url.host else { return nil }
        self.init(scheme: scheme, host: host, port: url.port)
    }

    @MainActor
    init?(_ origin: WKSecurityOrigin) {
        self.init(scheme: origin.protocol, host: origin.host, port: origin.port)
    }

    /// Reads a key from the settings file. Versions before 0.7.1 saved the host alone, which
    /// stands for https on the usual port.
    init?(key: String) {
        self.init(URL(string: key.contains("://") ? key : "https://\(key)"))
    }

    /// What the settings file calls the site: the host alone for an ordinary https site.
    var key: String { scheme == "https" ? title : serialized }

    /// The host, with the port when it isn't the usual one. For showing to people.
    var title: String {
        let name = host.contains(":") ? "[\(host)]" : host
        return port.map { "\(name):\($0)" } ?? name
    }

    /// The same as `location.origin` in a page.
    var serialized: String { "\(scheme)://\(title)" }

    var url: URL? { URL(string: serialized) }

    /// Whether nobody on the way can change its pages: an encrypted site, or this device itself.
    var isTrustworthy: Bool {
        scheme == "https" || host == "localhost" || host.hasSuffix(".localhost") || host == "::1"
            || (host.hasPrefix("127.") && host.split(separator: ".").count == 4 && host.allSatisfy { $0.isNumber || $0 == "." })
    }
}
