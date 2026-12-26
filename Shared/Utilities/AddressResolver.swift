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

    private static let knownSchemes: Set<String> = [
        "http", "https", "file", "about", "data", "blob", "ftp", "mailto"
    ]

    /// - Parameter searchTemplate: The search engine's address, with `%@` where the words go.
    public static func url(for rawInput: String, searchTemplate: String) -> URL? {
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }
        // 4. Everything that isn't an address is a search.
        return address(for: input) ?? searchURL(for: input, template: searchTemplate)
    }

    /// The address the user typed, or nil when the text is a search.
    public static func address(for rawInput: String) -> URL? {
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)

        // 2. Explicit scheme.
        if let schemeEnd = input.firstIndex(of: ":") {
            let scheme = input[..<schemeEnd].lowercased()
            if knownSchemes.contains(scheme), let url = URL(string: input),
               isAddress(url, scheme: scheme, rest: input[input.index(after: schemeEnd)...]) {
                return url
            }
        }

        // 3. Looks like a host.
        if !input.contains(" "), looksLikeHost(input) {
            let scheme = isLocalHost(String(hostPart(of: input))) ? "http" : "https"
            if let url = URL(string: "\(scheme)://\(input)") {
                return url
            }
        }
        return nil
    }

    /// Whether an address could just as well be the name of a file, such as `README.md`.
    public static func couldBeFileName(_ rawInput: String) -> Bool {
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address(for: input) != nil, !input.contains(where: { "/?#:".contains($0) }) else { return false }
        return input.split(separator: ".").last.map(TopLevelDomains.looksLikeFile) ?? false
    }

    /// Addresses on this Mac or the local network, which HTTPS-Only leaves on http.
    public static func isLocalAddress(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return isLocalHost(host)
    }

    public static func searchURL(for query: String, template: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        return URL(string: template.replacingOccurrences(of: "%@", with: encoded))
    }

    /// A short, friendly version of a URL for display, e.g. `apple.com/mac`.
    public static func displayString(for url: URL?) -> String {
        guard let url else { return "" }
        guard let host = url.host, url.scheme == "http" || url.scheme == "https" else {
            return url.absoluteString
        }
        var display = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if display.contains(":") { display = "[\(display)]" }
        if let port = url.port { display += ":\(port)" }
        if url.path != "/" && !url.path.isEmpty {
            display += url.path
        }
        return display
    }

    // MARK: - Private

    /// Whether text that starts with a known scheme is really an address, and not a search such
    /// as "about: the author" or "data: a definition".
    private static func isAddress(_ url: URL, scheme: String, rest: Substring) -> Bool {
        switch scheme {
        case "http", "https", "ftp":
            return !(url.host ?? "").isEmpty
        case "file":
            return rest.hasPrefix("//")
        case "data":
            return rest.contains(",") && rest.first?.isWhitespace == false
        default:
            return !rest.isEmpty && !rest.contains(where: \.isWhitespace)
        }
    }

    /// The host and port, without a path, query or fragment.
    private static func authority(of input: String) -> Substring {
        input[..<(input.firstIndex(where: { "/?#".contains($0) }) ?? input.endIndex)]
    }

    private static func hostPart(of input: String) -> Substring {
        let authority = authority(of: input)
        // IPv6 addresses are written in brackets, since they contain colons themselves.
        if authority.first == "[" {
            return authority.firstIndex(of: "]").map { authority[...$0] } ?? authority
        }
        return authority.lastIndex(of: ":").map { authority[..<$0] } ?? authority
    }

    private static func looksLikeHost(_ input: String) -> Bool {
        let host = hostPart(of: input)
        let port = authority(of: input).dropFirst(host.count)
        guard !host.isEmpty, port.isEmpty || (port.first == ":" && port.dropFirst().allSatisfy(\.isASCIIDigit)) else {
            return false
        }
        if host.first == "[" { return ipv6Bytes(host.dropFirst().dropLast()) != nil }
        if host.lowercased() == "localhost" { return true }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }) else { return false }
        if labels.allSatisfy({ $0.allSatisfy(\.isASCIIDigit) }) { return ipv4Bytes(host) != nil }

        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        for label in labels where label.unicodeScalars.contains(where: { !allowed.contains($0) }) {
            return false
        }
        return TopLevelDomains.contains(labels.last!)
    }

    /// Loopback, private and link-local addresses, `localhost` and Bonjour names. Numbers only
    /// count as a whole IP address: `10.example.com` is a public site.
    private static func isLocalHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") { return true }
        if let ip = ipv4Bytes(host) { return isLocalIPv4(ip) }
        guard let ip = ipv6Bytes(host) else { return false }
        let isLoopback = ip.dropLast().allSatisfy { $0 == 0 } && ip[15] == 1
        let isLinkLocal = ip[0] == 0xfe && ip[1] & 0xc0 == 0x80
        let isPrivate = ip[0] & 0xfe == 0xfc
        let isMappedIPv4 = ip[..<10].allSatisfy { $0 == 0 } && ip[10] == 0xff && ip[11] == 0xff
        return isLoopback || isLinkLocal || isPrivate || (isMappedIPv4 && isLocalIPv4(Array(ip[12...])))
    }

    private static func isLocalIPv4(_ ip: [UInt8]) -> Bool {
        switch (ip[0], ip[1]) {
        case (127, _), (10, _), (192, 168), (169, 254), (172, 16...31): true
        default: ip == [0, 0, 0, 0]
        }
    }

    private static func ipv4Bytes(_ host: some StringProtocol) -> [UInt8]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let bytes = parts.compactMap { $0.allSatisfy(\.isASCIIDigit) ? UInt8($0) : nil }
        return bytes.count == 4 ? bytes : nil
    }

    private static func ipv6Bytes(_ host: some StringProtocol) -> [UInt8]? {
        // A zone such as "%en0" names the network interface and isn't part of the address.
        let address = String(host.prefix { $0 != "%" })
        var bytes = [UInt8](repeating: 0, count: 16)
        return inet_pton(AF_INET6, address, &bytes) == 1 ? bytes : nil
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
