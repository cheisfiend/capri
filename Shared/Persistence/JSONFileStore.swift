import Foundation
import os

/// Where Capri keeps its files. Tests point it at a temporary folder.
@MainActor
enum StorageLocation {
    static var folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Capri", isDirectory: true)
    }()
}

/// Every store with a save waiting, so quitting can write them all.
@MainActor
enum PendingSaves {
    fileprivate static var flushes: [ObjectIdentifier: () -> Void] = [:]

    static func flushAll() {
        Array(flushes.values).forEach { $0() }
    }
}

/// Reads and writes one Codable value as a JSON file in Capri's Application Support folder.
///
/// Platform independent, so the Mac and iOS apps share their stores.
/// Saves are coalesced: many changes in a row produce one write shortly after the last.
/// Writes are atomic and happen in order on a background queue. A file that can't be read
/// is kept aside under another name, so a later save never destroys it.
@MainActor
final class JSONFileStore<Value: Codable & Sendable> {

    let fileURL: URL
    /// Whether there was a saved value and it could be read.
    private(set) var wasLoaded = false
    private var pendingValue: Value?
    private var pendingSave: Task<Void, Never>?
    private let queue: DispatchQueue

    init(name: String, folder: URL? = nil) {
        let folder = folder ?? StorageLocation.folder
        fileURL = folder.appendingPathComponent("\(name).json")
        queue = DispatchQueue(label: "Capri.JSONFileStore.\(name)", qos: .utility)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            storageLog.error("Can't create the data folder: \(error.localizedDescription, privacy: .public)")
        }
    }

    func load() -> Value? {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            setAside(because: error)
            return nil
        }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let value = try decoder.decode(Value.self, from: data)
            wasLoaded = true
            return value
        } catch {
            setAside(because: error)
            return nil
        }
    }

    /// Schedules a write of `value`, replacing any write still waiting.
    func save(_ value: Value, after delay: Duration = .milliseconds(600)) {
        pendingSave?.cancel()
        pendingValue = value
        PendingSaves.flushes[ObjectIdentifier(self)] = { self.flush() }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, let value = self.takePending() else { return }
            self.queue.async { [fileURL = self.fileURL] in write(value, to: fileURL) }
        }
    }

    /// Writes right away and waits until it is done, e.g. when the app is about to quit.
    func saveNow(_ value: Value) {
        _ = takePending()
        queue.sync { [fileURL] in write(value, to: fileURL) }
    }

    /// Writes a value that is still waiting, and waits for writes already under way.
    func flush() {
        if let value = takePending() {
            saveNow(value)
        } else {
            queue.sync {}
        }
    }

    /// Removes the file, and any save still waiting.
    func delete() {
        _ = takePending()
        queue.sync { [fileURL] in try? FileManager.default.removeItem(at: fileURL) }
    }

    /// Copies kept of files that couldn't be read.
    var damagedCopies: [URL] {
        let prefix = fileURL.deletingPathExtension().lastPathComponent + ".damaged-"
        let files = try? FileManager.default.contentsOfDirectory(
            at: fileURL.deletingLastPathComponent(), includingPropertiesForKeys: nil
        )
        return (files ?? []).filter { $0.lastPathComponent.hasPrefix(prefix) }
    }

    /// Deletes the kept copies, when the user erases what they held.
    func removeDamagedCopies() {
        damagedCopies.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    private func takePending() -> Value? {
        pendingSave?.cancel()
        pendingSave = nil
        PendingSaves.flushes[ObjectIdentifier(self)] = nil
        defer { pendingValue = nil }
        return pendingValue
    }

    private func setAside(because error: Error) {
        let name = fileURL.deletingPathExtension().lastPathComponent
        let copy = fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(name).damaged-\(UUID().uuidString.prefix(8)).json")
        storageLog.error("\(name, privacy: .public) can't be read and was kept as \(copy.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        do {
            try FileManager.default.moveItem(at: fileURL, to: copy)
        } catch {
            storageLog.error("Can't keep a copy of \(name, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}

private let storageLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Capri", category: "storage")

private func write<Value: Encodable>(_ value: Value, to url: URL) {
    do {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(value).write(to: url, options: [.atomic])
    } catch {
        storageLog.error("Can't save \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
    }
}
