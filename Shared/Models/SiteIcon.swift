import Foundation
import ImageIO

/// Choosing a page's icon from the ones it offers.
enum SiteIcon {

    /// An icon a page lists in its `<link>` elements.
    struct Candidate: Equatable, Sendable {
        var url: URL
        /// Its longest side in pixels, or nil when the page doesn't say.
        var size: Int?
        var isVector = false
        /// Meant for a Home Screen: always large, and with a background.
        var isTouchIcon = false
    }

    /// Finds the page's icons. Icons for the other appearance, light or dark, are left out.
    static let script = """
    (() => [...document.querySelectorAll("link[rel~='icon' i], link[rel~='apple-touch-icon' i]")]
      .filter((link) => link.href && (!link.media || matchMedia(link.media).matches))
      .map((link) => ({ href: link.href, sizes: link.getAttribute("sizes") || "",
                        type: link.type || "", rel: link.rel.toLowerCase() })))()
    """

    /// Finds out whether the page itself can load an icon, which the block lists may not allow.
    static let probe = """
    return await new Promise((resolve) => {
      const image = new Image();
      image.referrerPolicy = "no-referrer";
      image.onload = () => resolve(true);
      image.onerror = () => resolve(false);
      setTimeout(() => resolve(false), 8000);
      image.src = address;
    });
    """

    static func candidates(from result: Any?) -> [Candidate] {
        (result as? [[String: Any]] ?? []).compactMap { link in
            guard let url = (link["href"] as? String).flatMap(URL.init(string:)) else { return nil }
            let sizes = (link["sizes"] as? String ?? "").lowercased()
            let size = sizes.split(separator: " ").compactMap { $0.split(separator: "x").first.flatMap { Int($0) } }.max()
            let isVector = (link["type"] as? String ?? "").contains("svg") || url.pathExtension.lowercased() == "svg" || sizes == "any"
            return Candidate(url: url, size: size, isVector: isVector,
                             isTouchIcon: (link["rel"] as? String ?? "").contains("apple-touch-icon"))
        }
    }

    /// The icons worth trying, best first, ending with `/favicon.ico`.
    ///
    /// Capri shows icons at up to 20 points, so the best one is a little larger than 40 pixels.
    static func ranked(_ candidates: [Candidate], page: URL) -> [URL] {
        func cost(_ candidate: Candidate) -> Int {
            if candidate.isVector { return 0 }
            if candidate.isTouchIcon { return 400 }
            guard let size = candidate.size else { return 300 }
            // Too small looks blurry; too large only costs time.
            return size >= 32 ? 1 + abs(size - 48) / 4 : 200 + (32 - size)
        }
        // Later icons win a tie, as they do in browsers.
        var urls = candidates.enumerated()
            .sorted { (cost($0.element), -$0.offset) < (cost($1.element), -$1.offset) }
            .prefix(3)
            .map(\.element.url)
        if let fallback = URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL, !urls.contains(fallback) {
            urls.append(fallback)
        }
        return urls
    }

    /// Whether data really is an image. Some sites answer a request for an icon with a web page.
    static func isImage(_ data: Data) -> Bool {
        if let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
           CGImageSourceGetType(source) != nil {
            return true
        }
        let start = String(decoding: data.prefix(1_024), as: UTF8.self).lowercased()
        return start.contains("<svg") && !start.contains("<html")
    }
}
