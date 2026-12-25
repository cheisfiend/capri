import Foundation

/// The filter lists Capri uses, by the EasyList authors (https://easylist.to).
enum FilterListSource: String, CaseIterable, Sendable {
    case easyList = "easylist"
    case easyPrivacy = "easyprivacy"

    var address: URL { URL(string: "https://easylist.to/easylist/\(rawValue).txt")! }
}

enum FilterListError: LocalizedError {
    case unreadable, download

    var errorDescription: String? {
        switch self {
        case .unreadable: "The list isn't what was expected."
        case .download: "The list couldn't be downloaded."
        }
    }
}

/// Reads the filter lists: a downloaded copy when there is one, else the copy in the app.
@MainActor
final class FilterListFiles {

    /// Says which versions of the lists are in use.
    struct Key: Equatable {
        private(set) var versions: [String]

        init(_ texts: [FilterListSource: String]) {
            self.init(headers: FilterListSource.allCases.map { texts[$0].map { String($0.prefix(600)) } })
        }

        fileprivate init(headers: [String?]) {
            versions = headers.map { $0.flatMap(Self.version) ?? "0" }
        }

        /// The part of a compiled list's name that goes with these versions.
        var suffix: String { versions.joined(separator: "-") }

        func isOlder(than other: Key) -> Bool { zip(versions, other.versions).contains { $0 < $1 } }

        /// When the older of the lists was published. Versions look like 202612252200, in UTC.
        var date: Date? {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "UTC")
            formatter.dateFormat = "yyyyMMddHHmm"
            let dates = versions.compactMap(formatter.date)
            return dates.count == versions.count ? dates.min() : nil
        }

        private static func version(in header: String) -> String? {
            guard let line = header.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("! Version:") }) else { return nil }
            let digits = line.dropFirst(10).filter { $0.isASCII && $0.isNumber }
            return digits.isEmpty ? nil : String(digits.prefix(14))
        }
    }

    typealias Fetch = @Sendable (URL) async throws -> Data

    private let builtIn: URL
    private let folder: URL
    private let fetch: Fetch
    private var cachedKey: Key?

    /// - Parameters:
    ///   - builtIn: Where the lists that come with the app are, if not in its bundle.
    ///   - folder: Where downloaded lists go, if not with Capri's other files.
    init(builtIn: URL? = nil, folder: URL? = nil, fetch: @escaping Fetch = FilterListFiles.fetch) {
        self.builtIn = builtIn ?? Bundle(for: FilterListFiles.self).resourceURL ?? Bundle.main.bundleURL
        self.folder = folder ?? StorageLocation.folder.appendingPathComponent("BlockLists", isDirectory: true)
        self.fetch = fetch
    }

    var hasDownloads: Bool {
        FilterListSource.allCases.allSatisfy { FileManager.default.fileExists(atPath: downloaded($0).path) }
    }

    /// The versions in use.
    var key: Key {
        if let cachedKey { return cachedKey }
        let key = Self.key(of: currentFolder)
        cachedKey = key
        return key
    }

    /// Reads the versions from the start of each file.
    private static func key(of folder: URL) -> Key {
        Key(headers: FilterListSource.allCases.map { source in
            guard let file = try? FileHandle(forReadingFrom: address(of: source, in: folder)) else { return nil }
            defer { try? file.close() }
            return (try? file.read(upToCount: 600)).flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) }
        })
    }

    func load() async throws -> [FilterListSource: String] {
        let addresses = FilterListSource.allCases.map { ($0, current($0)) }
        return try await Task.detached {
            try Dictionary(uniqueKeysWithValues: addresses.map { ($0, try String(contentsOf: $1, encoding: .utf8)) })
        }.value
    }

    /// Fetches every list, checking that each really is one before any is used.
    func download() async throws -> [FilterListSource: String] {
        var texts: [FilterListSource: String] = [:]
        for source in FilterListSource.allCases {
            let data = try await fetch(source.address)
            // A half-finished or emptied list would quietly switch blocking off.
            let expected = (try? FileManager.default.attributesOfItem(atPath: current(source).path)[.size] as? Int) ?? 0
            guard data.count > expected / 2, data.count < 30_000_000,
                  let text = String(data: data, encoding: .utf8), text.hasPrefix("[Adblock Plus") else {
                throw FilterListError.unreadable
            }
            texts[source] = text
        }
        return texts
    }

    /// Saves downloaded lists for the next launch.
    func keep(_ texts: [FilterListSource: String]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (source, text) in texts { try Data(text.utf8).write(to: downloaded(source), options: .atomic) }
        cachedKey = nil
    }

    func removeDownloads() {
        for source in FilterListSource.allCases { try? FileManager.default.removeItem(at: downloaded(source)) }
        cachedKey = nil
    }

    /// When new lists were last looked for.
    var lastCheck: Date? {
        try? checkFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    func markChecked() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data().write(to: checkFile)
    }

    private var checkFile: URL { folder.appendingPathComponent("checked") }

    private static func address(of source: FilterListSource, in folder: URL) -> URL {
        folder.appendingPathComponent("\(source.rawValue).txt")
    }

    private func downloaded(_ source: FilterListSource) -> URL { Self.address(of: source, in: folder) }
    private func current(_ source: FilterListSource) -> URL { Self.address(of: source, in: currentFolder) }

    /// Downloads are used only together, and only while they are newer than the app's own.
    private var currentFolder: URL {
        guard hasDownloads else { return builtIn }
        return Self.key(of: folder).isOlder(than: Self.key(of: builtIn)) ? builtIn : folder
    }

    /// Nothing but the address goes out: no cookies, and no identifier of any kind.
    nonisolated static let fetch: Fetch = { url in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw FilterListError.download }
        return data
    }
}
