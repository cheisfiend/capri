import CloudKit
import Foundation
import os

/// Moves items through the user's private iCloud database, with CloudKit's own sync engine.
///
/// Each item is a record in one zone. What it holds is in an encrypted field; the record's name
/// has the kind of item and a random identifier or, for a setting, the setting's name.
@MainActor
final class CloudTransport: SyncTransport {

    enum Event {
        case working, finished
        case failed(String)
        /// The user signed out, or into another account.
        case accountChanged
        /// The user deleted Capri's data in iCloud settings.
        case dataDeleted
    }

    private static let zone = CKRecordZone(zoneName: "Capri")
    private static let recordType = "Item"

    private let coordinator: SyncCoordinator
    private let onEvent: (Event) -> Void
    private var engine: CKSyncEngine!
    private var isStopped = false
    private var rounds = SyncRounds()

    init(container: String, coordinator: SyncCoordinator, onEvent: @escaping (Event) -> Void) {
        self.coordinator = coordinator
        self.onEvent = onEvent
        let state = coordinator.ledger.engineState.flatMap {
            try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0)
        }
        engine = CKSyncEngine(.init(database: CKContainer(identifier: container).privateCloudDatabase,
                                    stateSerialization: state, delegate: self))
        engine.state.add(pendingDatabaseChanges: [.saveZone(Self.zone)])
    }

    func stop() {
        isStopped = true
        let engine = engine
        Task { await engine?.cancelOperations() }
    }

    /// Syncs now, rather than when the system finds it convenient.
    func syncNow() async {
        guard !isStopped else { return }
        // What the server refused before gets another try.
        save(Array(rounds.unsaved.keys))
        var kind = SyncRounds.Kind.fetch
        do {
            begin(.fetch)
            try await engine.fetchChanges()
            guard !isStopped else { return }
            coordinator.finishFirstMerge()
            end(.fetch)
            kind = .send
            begin(.send)
            try await engine.sendChanges()
        } catch {
            rounds.fail(kind, Self.message(for: error))
        }
        if !isStopped { end(kind) }
    }

    private func begin(_ kind: SyncRounds.Kind) {
        rounds.begin(kind)
        onEvent(.working)
    }

    /// The engine says that a round is over, not whether it worked.
    private func end(_ kind: SyncRounds.Kind) {
        rounds.end(kind)
        onEvent(rounds.problem.map { .failed($0) } ?? .finished)
    }

    // MARK: SyncTransport

    func save(_ ids: [SyncID]) {
        if !ids.isEmpty { engine.state.add(pendingRecordZoneChanges: ids.map { .saveRecord(Self.recordID($0)) }) }
    }

    func delete(_ ids: [SyncID]) {
        if !ids.isEmpty { engine.state.add(pendingRecordZoneChanges: ids.map { .deleteRecord(Self.recordID($0)) }) }
    }

    func cancel(_ ids: [SyncID]) {
        guard !ids.isEmpty else { return }
        ids.forEach { rounds.settled($0) }
        engine.state.remove(pendingRecordZoneChanges: ids.flatMap {
            [.saveRecord(Self.recordID($0)), .deleteRecord(Self.recordID($0))]
        })
    }

    // MARK: Records

    private static func recordID(_ id: SyncID) -> CKRecord.ID { CKRecord.ID(recordName: id.name, zoneID: zone.zoneID) }

    private func record(for recordID: CKRecord.ID) -> CKRecord? {
        guard let id = SyncID(name: recordID.recordName), let item = coordinator.outgoing(id) else {
            engine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
            SyncID(name: recordID.recordName).map { rounds.settled($0) }
            return nil
        }
        let record = item.system.flatMap(Self.record(fromSystemFields:)) ?? CKRecord(recordType: Self.recordType, recordID: recordID)
        record["modified"] = item.modified
        record.encryptedValues["payload"] = item.payload
        return record
    }

    private static func item(from record: CKRecord) -> RemoteItem? {
        guard let id = SyncID(name: record.recordID.recordName),
              let payload = record.encryptedValues["payload"] as? Data else { return nil }
        return RemoteItem(id: id, payload: payload, modified: record["modified"] as? Double ?? 0, system: systemFields(of: record))
    }

    private static func systemFields(of record: CKRecord) -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archiver)
        archiver.finishEncoding()
        return archiver.encodedData
    }

    private static func record(fromSystemFields data: Data) -> CKRecord? {
        guard let archive = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        archive.requiresSecureCoding = true
        defer { archive.finishDecoding() }
        return CKRecord(coder: archive)
    }

    private static func message(for error: Error) -> String {
        switch (error as? CKError)?.code {
        case .notAuthenticated, .accountTemporarilyUnavailable: "Sign in to iCloud in Settings to sync."
        case .networkUnavailable, .networkFailure: "Capri will sync again when you're online."
        case .quotaExceeded: "Your iCloud storage is full."
        default: error.localizedDescription
        }
    }
}

private let syncLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Capri", category: "sync")

extension CloudTransport: CKSyncEngineDelegate {

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard !isStopped else { return nil }
        let changes = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { await self.record(for: $0) }
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard !isStopped else { return }
        switch event {
        case .stateUpdate(let update):
            coordinator.remember(engineState: try? JSONEncoder().encode(update.stateSerialization))

        case .accountChange(let change):
            switch change.changeType {
            case .signIn(let user):
                // Also comes the first time the engine runs, when nothing has changed.
                if let known = coordinator.ledger.account, known != user.recordName { return onEvent(.accountChanged) }
                coordinator.remember(account: user.recordName)
            case .signOut, .switchAccounts: onEvent(.accountChanged)
            @unknown default: break
            }

        case .fetchedDatabaseChanges(let changes):
            for deletion in changes.deletions where deletion.zoneID == Self.zone.zoneID {
                if deletion.reason == .purged { return onEvent(.dataDeleted) }
                syncEngine.state.add(pendingDatabaseChanges: [.saveZone(Self.zone)])
                coordinator.sendAllAgain()
            }

        case .fetchedRecordZoneChanges(let changes):
            coordinator.receive(changes.modifications.compactMap { Self.item(from: $0.record) },
                                deleted: changes.deletions.compactMap { SyncID(name: $0.recordID.recordName) })

        case .sentRecordZoneChanges(let sent):
            handle(sent, syncEngine)

        case .sentDatabaseChanges(let sent):
            for failure in sent.failedZoneSaves {
                syncLog.error("Can't make the zone: \(failure.error.localizedDescription, privacy: .public)")
                rounds.fail(.send, Self.message(for: failure.error))
            }

        case .willFetchChanges: begin(.fetch)
        case .willSendChanges: begin(.send)
        case .didFetchChanges: end(.fetch)
        case .didSendChanges: end(.send)
        case .willFetchRecordZoneChanges, .didFetchRecordZoneChanges: break
        @unknown default: break
        }
    }

    private func handle(_ sent: CKSyncEngine.Event.SentRecordZoneChanges, _ engine: CKSyncEngine) {
        for record in sent.savedRecords {
            guard let id = SyncID(name: record.recordID.recordName) else { continue }
            rounds.settled(id)
            coordinator.didSave(id, system: Self.systemFields(of: record))
        }
        for recordID in sent.deletedRecordIDs { SyncID(name: recordID.recordName).map(coordinator.didDelete) }

        for failure in sent.failedRecordSaves {
            guard let id = SyncID(name: failure.record.recordID.recordName) else { continue }
            switch failure.error.code {
            case .serverRecordChanged:
                // Another device was first. The coordinator picks, and sends ours again if it wins.
                if let item = failure.error.serverRecord.flatMap(Self.item) { coordinator.receive([item]) }
            case .zoneNotFound, .userDeletedZone:
                engine.state.add(pendingDatabaseChanges: [.saveZone(Self.zone)])
                coordinator.isMissing(id)
            case .unknownItem: coordinator.isMissing(id)
            case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable, .requestRateLimited,
                 .notAuthenticated, .accountTemporarilyUnavailable, .operationCancelled, .batchRequestFailed:
                // The engine tries again by itself.
                if ![.operationCancelled, .batchRequestFailed].contains(failure.error.code) {
                    rounds.fail(.send, Self.message(for: failure.error))
                }
            default:
                syncLog.error("Can't save an item: \(failure.error.localizedDescription, privacy: .public)")
                rounds.refused(id, Self.message(for: failure.error))
            }
        }
        for (recordID, error) in sent.failedRecordDeletes where [.unknownItem, .zoneNotFound].contains(error.code) {
            SyncID(name: recordID.recordName).map(coordinator.didDelete)
        }
    }
}
