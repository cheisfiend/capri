import Foundation

/// Turns whatever the user typed into the address field into a URL to load.
///
/// Rules, in order:
/// 1. Empty input resolves to nothing.
/// 2. Input with a scheme we understand (`https://`, `file://`, `about:` …) is used as is.
/// 3. Input that looks like a host (`apple.com`, `localhost:3000`, `192.168.1.1/admin`)
///    gets `https://` (or `http://` for local addresses) prepended.
/// 4. Everything else becomes a search query.
///
/// This type has no platform dependencies so it can be shared with a future iOS app.
public enum AddressResolver {

    public static var searchTemplate = "https://duckduckgo.com/?q=%@"

    private static let knownSchemes: Set<String> = [
        "http", "https", "file", "about", "data", "blob", "ftp", "mailto"
    ]

    public static func url(for rawInput: String) -> URL? {
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }

        // 2. Explicit scheme.
        if let schemeEnd = input.firstIndex(of: ":") {
            let scheme = input[..<schemeEnd].lowercased()
            if knownSchemes.contains(scheme), let url = URL(string: input) {
                return url
            }
        }

        // 3. Looks like a host.
        if !input.contains(" "), looksLikeHost(input) {
            let scheme = isLocal(input) ? "http" : "https"
            if let url = URL(string: "\(scheme)://\(input)") {
                return url
            }
        }

        // 4. Search.
        return searchURL(for: input)
    }

    /// Addresses on this Mac or the local network, which HTTPS-Only leaves on http.
    public static func isLocalAddress(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return isLocal(host)
    }

    public static func searchURL(for query: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        return URL(string: searchTemplate.replacingOccurrences(of: "%@", with: encoded))
    }

    /// A short, friendly version of a URL for display, e.g. `apple.com/mac`.
    public static func displayString(for url: URL?) -> String {
        guard let url else { return "" }
        guard let host = url.host, url.scheme == "http" || url.scheme == "https" else {
            return url.absoluteString
        }
        var display = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if url.path != "/" && !url.path.isEmpty {
            display += url.path
        }
        return display
    }

    // MARK: - Private

    private static func hostPart(of input: String) -> Substring {
        let end = input.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? input.endIndex
        let hostAndPort = input[..<end]
        if let colon = hostAndPort.lastIndex(of: ":") {
            return hostAndPort[..<colon]
        }
        return hostAndPort
    }

    private static func looksLikeHost(_ input: String) -> Bool {
        let host = hostPart(of: input)
        if host.isEmpty { return false }
        if host.lowercased() == "localhost" { return true }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        for label in labels where label.unicodeScalars.contains(where: { !allowed.contains($0) }) {
            return false
        }
        // The last label must be a TLD (letters) or the host must be an IPv4 address.
        let last = labels.last!
        let isIPv4 = labels.count == 4 && labels.allSatisfy { $0.allSatisfy(\.isNumber) }
        return isIPv4 || (last.count >= 2 && last.allSatisfy(\.isLetter))
    }

    private static func isLocal(_ input: String) -> Bool {
        let host = hostPart(of: input).lowercased()
        return host == "localhost"
            || host.hasSuffix(".local")
            || host.hasPrefix("127.")
            || host.hasPrefix("192.168.")
            || host.hasPrefix("10.")
    }
}
