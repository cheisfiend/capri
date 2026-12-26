import Foundation

/// Keeps track of whether sync really worked, from the rounds of getting and sending changes.
///
/// A round always ends, whether or not everything in it went through. A failure stays until a
/// later round of the same kind works, and one about an item until that item is saved.
struct SyncRounds {
    enum Kind: Hashable { case fetch, send }

    private var failures: [Kind: String] = [:]
    private var failedThisRound: Set<Kind> = []
    /// Items the server refused, with the reason. They are sent again in a later round.
    private(set) var unsaved: [SyncID: String] = [:]

    /// What to tell the user, or nil when all is well.
    var problem: String? {
        failures[.fetch] ?? failures[.send] ?? unsaved.min { $0.key.name < $1.key.name }?.value
    }

    mutating func begin(_ kind: Kind) { failedThisRound.remove(kind) }

    mutating func fail(_ kind: Kind, _ message: String) {
        failures[kind] = message
        failedThisRound.insert(kind)
    }

    mutating func end(_ kind: Kind) {
        if !failedThisRound.contains(kind) { failures[kind] = nil }
    }

    mutating func refused(_ id: SyncID, _ message: String) { unsaved[id] = message }

    /// The item was saved, or no longer has to be.
    mutating func settled(_ id: SyncID) { unsaved[id] = nil }
}
