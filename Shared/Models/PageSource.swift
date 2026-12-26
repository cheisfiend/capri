import Foundation
import WebKit

/// Gets a page's HTML as the server sent it, before scripts changed it.
///
/// WebKit has no direct way to ask, so this downloads the page again through the web view, which
/// uses its cache and cookies, into a temporary file that is deleted right after it is read.
@MainActor
final class PageSource: NSObject, WKDownloadDelegate {

    private var continuation: CheckedContinuation<String, Error>?
    private var encoding: String?
    private static let prefix = "Source-"
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)\(UUID().uuidString)")
    private static var running: Set<PageSource> = []

    static func load(from webView: WKWebView) async throws -> String {
        guard let url = webView.url else { throw URLError(.badURL) }
        let source = PageSource()
        running.insert(source)
        defer {
            running.remove(source)
            try? FileManager.default.removeItem(at: source.file)
        }
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad)
        return try await withCheckedThrowingContinuation { continuation in
            source.continuation = continuation
            webView.startDownload(using: request) { $0.delegate = source }
        }
    }

    /// Deletes files left behind when Capri ended while it was reading one.
    static func removeLeftovers(in folder: URL = FileManager.default.temporaryDirectory) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(prefix)
            && UUID(uuidString: String(file.lastPathComponent.dropFirst(prefix.count))) != nil {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func finish(_ result: Result<String, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }

    static func decode(_ data: Data, encodingName: String?) -> String {
        if let encodingName {
            let encoding = CFStringConvertIANACharSetNameToEncoding(encodingName as CFString)
            if encoding != kCFStringEncodingInvalidId,
               let text = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))) {
                return text
            }
        }
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: Unicode.ASCII.self)
    }

    // MARK: WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor (URL?) -> Void) {
        encoding = response.textEncodingName
        completionHandler(file)
    }

    func downloadDidFinish(_ download: WKDownload) {
        finish(Result { Self.decode(try Data(contentsOf: file), encodingName: encoding) })
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        finish(.failure(error))
    }
}
