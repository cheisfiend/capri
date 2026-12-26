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

/// Every store with a save waiting or under way, so quitting can write them all.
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
/// is kept aside under another name, so a later save never destroys it, and the user is told.
@MainActor
final class JSONFileStore<Value: Codable & Sendable> {

    let fileURL: URL
    /// Whether there was a saved value and it could be read.
    private(set) var wasLoaded = false
    private var pendingValue: Value?
    private var pendingSave: Task<Void, Never>?
    /// When the oldest change that isn't saved yet was made.
    private var waitingSince: ContinuousClock.Instant?
    /// Goes up with every save, to tell whether one that finished was the last.
    private var generation = 0
    private let queue: DispatchQueue
    private let name: String
    private let backupURL: URL?

    /// Changes that keep coming can't put off saving for longer than this.
    private let longestDelay: Duration = .seconds(5)

    /// - Parameter keepsBackup: Keeps the file as it was when it was last read, and goes back to
    ///   that when it can't be read. For what the user made and can't get back otherwise.
    init(name: String, folder: URL? = nil, keepsBackup: Bool = false) {
        self.name = name
        let folder = folder ?? StorageLocation.folder
        fileURL = folder.appendingPathComponent("\(name).json")
        backupURL = keepsBackup ? folder.appendingPathComponent("\(name).backup.json") : nil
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
            return setAside(because: error)
        }
        do {
            let value = try Self.decode(data)
            wasLoaded = true
            if let backupURL {
                queue.async {
                    do { try data.write(to: backupURL, options: .atomic) } catch {
                        storageLog.error("Can't back up: \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
            return value
        } catch {
            return setAside(because: error)
        }
    }

    private static func decode(_ data: Data) throws -> Value {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Value.self, from: data)
    }

    /// Schedules a write of `value`, replacing any write still waiting.
    func save(_ value: Value, after delay: Duration = .milliseconds(600)) {
        pendingSave?.cancel()
        pendingValue = value
        generation += 1
        // Stays until the write is done, so quitting waits for that too.
        PendingSaves.flushes[ObjectIdentifier(self)] = { self.flush() }
        let start = waitingSince ?? .now
        waitingSince = start
        let deadline = min(ContinuousClock.now + delay, max(start + longestDelay, .now))
        pendingSave = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled, let self, let value = self.takePending() else { return }
            let generation = self.generation
            self.queue.async { [fileURL = self.fileURL] in
                let error = write(value, to: fileURL)
                Task { @MainActor in
                    self.report(error)
                    if self.generation == generation { PendingSaves.flushes[ObjectIdentifier(self)] = nil }
                }
            }
        }
    }

    private func report(_ error: Error?) {
        if let error {
            StorageProblems.shared.report(.notSaved(name: name, reason: error.localizedDescription))
        } else {
            StorageProblems.shared.saved(name)
        }
    }

    /// Writes right away and waits until it is done, e.g. when the app is about to quit.
    func saveNow(_ value: Value) {
        _ = takePending()
        generation += 1
        PendingSaves.flushes[ObjectIdentifier(self)] = nil
        report(queue.sync { [fileURL] in write(value, to: fileURL) })
    }

    /// Writes a value that is still waiting, and waits for writes already under way.
    func flush() {
        if let value = takePending() {
            saveNow(value)
        } else {
            queue.sync {}
            PendingSaves.flushes[ObjectIdentifier(self)] = nil
        }
    }

    /// Removes the file, and any save still waiting.
    func delete() {
        _ = takePending()
        generation += 1
        PendingSaves.flushes[ObjectIdentifier(self)] = nil
        queue.sync { [fileURL] in try? FileManager.default.removeItem(at: fileURL) }
    }

    /// Copies kept of files that couldn't be read.
    var damagedCopies: [URL] {
        let prefix = name + ".damaged-"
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
        waitingSince = nil
        defer { pendingValue = nil }
        return pendingValue
    }

    /// Keeps a file that can't be read under another name. Returns the backup, if there is one.
    private func setAside(because error: Error) -> Value? {
        let copy = fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(name).damaged-\(UUID().uuidString.prefix(8)).json")
        storageLog.error("\(self.name, privacy: .public) can't be read and was kept as \(copy.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        do {
            try FileManager.default.moveItem(at: fileURL, to: copy)
        } catch {
            storageLog.error("Can't keep a copy of \(self.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
        let backup = backupURL.flatMap { try? Data(contentsOf: $0) }.flatMap { try? Self.decode($0) }
        StorageProblems.shared.report(.damaged(name: name, copy: copy, isRestored: backup != nil))
        return backup
    }
}

private let storageLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Capri", category: "storage")

private func write<Value: Encodable>(_ value: Value, to url: URL) -> Error? {
    do {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(value).write(to: url, options: [.atomic])
        return nil
    } catch {
        storageLog.error("Can't save \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        return error
    }
}
