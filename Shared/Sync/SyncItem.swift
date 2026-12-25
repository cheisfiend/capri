import Foundation

/// The kinds of things that sync, each item on its own.
enum SyncKind: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
    /// A bookmark or a folder, with the folder it is in.
    case bookmark
    /// One visit in the history.
    case visit
    case workspace
    /// One setting that isn't at its default.
    case setting
}

/// Names one item, the same on every device.
struct SyncID: Hashable, Codable, Sendable {
    var kind: SyncKind
    var key: String

    var name: String { "\(kind.rawValue).\(key)" }

    init(_ kind: SyncKind, _ key: String) { (self.kind, self.key) = (kind, key) }

    init?(name: String) {
        guard let dot = name.firstIndex(of: "."), let kind = SyncKind(rawValue: String(name[..<dot])) else { return nil }
        self.init(kind, String(name[name.index(after: dot)...]))
    }
}

/// An item as it is in iCloud.
struct RemoteItem: Codable, Equatable, Sendable {
    var id: SyncID
    var payload: Data
    /// When the user made the change, in seconds since 1970.
    var modified: TimeInterval
    /// What the cloud needs to accept a newer version, kept without looking at it.
    var system: Data?
}

enum SyncCoding {
    /// The same value always gives the same bytes, so comparing them tells whether it changed.
    static func encode(_ value: some Encodable) -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)) ?? Data()
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) -> Value? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }

    /// A short fingerprint (FNV-1a) that stays the same from launch to launch.
    static func digest(_ bytes: some Sequence<UInt8>) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 36)
    }
}

/// What the device remembers about the last sync, so it can tell what changed since.
struct SyncLedger: Codable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        /// The fingerprint of the item when it was last looked at.
        var digest: String
        var modified: TimeInterval
        /// Whether the cloud doesn't have this version yet.
        var isDirty: Bool
        var system: Data?
    }

    /// Whether everything already in the cloud has been brought in once. Nothing is sent before.
    var hasMerged = false
    var entries: [SyncKind: [String: Entry]] = [:]
    /// Items deleted here that the cloud still has, and when they were deleted.
    var tombstones: [SyncKind: [String: TimeInterval]] = [:]
    var bookmarks: [String: BookmarkRecord] = [:]
    /// Newer versions of workspaces that are open in a window, for when they no longer are.
    var waiting: [String: RemoteItem] = [:]
    /// CloudKit's own notes on where it was.
    var engineState: Data?
    /// Which iCloud account this is about.
    var account: String?

    subscript(id: SyncID) -> Entry? {
        get { entries[id.kind]?[id.key] }
        set { entries[id.kind, default: [:]][id.key] = newValue }
    }

    func deletionDate(of id: SyncID) -> TimeInterval? { tombstones[id.kind]?[id.key] }
    mutating func setDeletionDate(_ date: TimeInterval?, of id: SyncID) { tombstones[id.kind, default: [:]][id.key] = date }
}
