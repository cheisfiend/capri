import Foundation

/// Reads and writes one Codable value as a JSON file in Capri's Application Support folder.
///
/// Platform independent, so the macOS app and a future iOS app can share their stores.
/// Saves are coalesced: many changes in a row produce one write shortly after the last.
@MainActor
final class JSONFileStore<Value: Codable> {

    let fileURL: URL
    private var pendingSave: Task<Void, Never>?

    init(name: String) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let folder = base.appendingPathComponent("Capri", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("\(name).json")
    }

    func load() -> Value? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Value.self, from: data)
    }

    /// Schedules a write of `value`, replacing any write still waiting.
    func save(_ value: Value, after delay: Duration = .milliseconds(600)) {
        pendingSave?.cancel()
        pendingSave = Task { [fileURL] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            Self.write(value, to: fileURL)
        }
    }

    /// Writes right away, e.g. when the app is about to quit.
    func saveNow(_ value: Value) {
        pendingSave?.cancel()
        pendingSave = nil
        Self.write(value, to: fileURL)
    }

    private static func write(_ value: Value, to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: [.atomic])
    }
}
