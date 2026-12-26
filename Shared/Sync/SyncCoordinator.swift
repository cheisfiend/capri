import Combine
import Foundation

/// Carries items to and from the other devices.
@MainActor
protocol SyncTransport: AnyObject {
    func save(_ ids: [SyncID])
    func delete(_ ids: [SyncID])
    /// Takes back saves and deletions that haven't gone out.
    func cancel(_ ids: [SyncID])
}

/// Finds out what changed on this device, brings in what changed on others, and decides when
/// both changed the same thing. Knows nothing about CloudKit, so it can be tested without it.
///
/// The rules:
/// - Every bookmark, folder, visit, workspace and setting is an item of its own.
/// - When two devices change the same item, the later change wins.
/// - A change wins from a deletion, except in the history, where a deletion always wins.
/// - The first time, everything from both sides is kept, and settings in the cloud win.
@MainActor
final class SyncCoordinator {

    weak var transport: SyncTransport?
    private(set) var ledger: SyncLedger
    private let file: JSONFileStore<SyncLedger>
    private var saveTask: Task<Void, Never>?

    private let bookmarks: BookmarkStore
    private let history: HistoryStore
    private let workspaces: WorkspaceStore
    private let settings: SettingsStore

    private var observers: Set<AnyCancellable> = []
    /// The version of each item that is on its way to the cloud.
    private var underWay: [SyncID: String] = [:]

    /// History stays out of it on a device that clears its own whenever Capri quits, since that
    /// would clear it everywhere.
    private var syncsHistory: Bool { !settings.values.clearHistoryOnQuit }
    private var kinds: [SyncKind] { SyncKind.allCases.filter { $0 != .visit || syncsHistory } }

    init(bookmarks: BookmarkStore, history: HistoryStore, workspaces: WorkspaceStore, settings: SettingsStore, folder: URL? = nil) {
        (self.bookmarks, self.history, self.workspaces, self.settings) = (bookmarks, history, workspaces, settings)
        file = JSONFileStore(name: "Sync", folder: folder)
        ledger = file.load() ?? SyncLedger()
        // A file that couldn't be read leaves a store empty. That must not look like the user
        // deleted everything, so start over and get it all back from the cloud.
        let isIntact: [SyncKind: Bool] = [
            .bookmark: bookmarks.wasLoaded, .visit: history.wasLoaded, .workspace: workspaces.wasLoaded, .setting: settings.wasLoaded,
        ]
        if SyncKind.allCases.contains(where: { isIntact[$0] == false && ledger.entries[$0]?.isEmpty == false }) {
            ledger = SyncLedger(account: ledger.account)
        }
    }

    // MARK: - Starting and stopping

    /// Starts following changes. Everything the cloud doesn't have yet is offered to it again.
    func start() {
        applyWaiting()
        scan()
        if ledger.hasMerged { sendEverythingUnsent() }

        func follow(_ changes: some Publisher<Void, Never>, _ kind: SyncKind) {
            changes.dropFirst().debounce(for: .seconds(2), scheduler: DispatchQueue.main).sink { [weak self] in
                MainActor.assumeIsolated { self?.scan([kind]) }
            }
            .store(in: &observers)
        }
        follow(bookmarks.$root.map { _ in }, .bookmark)
        follow(history.$entries.map { _ in }, .visit)
        follow(workspaces.$workspaces.map { _ in }, .workspace)
        follow(settings.$values.map { _ in }, .setting)
        // The window may still be putting the workspace's tabs away.
        workspaces.onRelease = { [weak self] in Task { @MainActor in self?.applyWaiting() } }
    }

    /// Stops following changes. What was synced is remembered, so starting again only has to
    /// deal with what changed in between, deletions included.
    func stop() {
        observers = []
        workspaces.onRelease = nil
        underWay = [:]
        persist()
    }

    /// Forgets the last sync, for a different account. Nothing the user has is touched.
    func reset(account: String? = nil) {
        ledger = SyncLedger(account: account)
        underWay = [:]
        persist()
    }

    // MARK: - Changes made here

    /// Looks for what changed since the last time.
    func scan(_ wanted: [SyncKind] = SyncKind.allCases, now: Date = .now) {
        if !syncsHistory, ledger.entries[.visit] != nil {
            // Forget the visits, so clearing them here isn't taken for deleting them everywhere.
            ledger.entries[.visit] = nil
            ledger.tombstones[.visit] = nil
        }
        var saves: [SyncID] = [], deletions: [SyncID] = []
        for kind in wanted where kinds.contains(kind) {
            let current = digests(of: kind)
            let known = ledger.entries[kind] ?? [:]
            for (key, digest) in current where known[key]?.digest != digest {
                let id = SyncID(kind, key)
                // Until the first merge there is no telling when something changed, so the cloud wins.
                ledger[id] = .init(digest: digest, modified: ledger.hasMerged ? now.timeIntervalSince1970 : 0,
                                   isDirty: true, system: known[key]?.system)
                ledger.setDeletionDate(nil, of: id)
                if kind == .workspace { ledger.waiting[key] = nil }
                saves.append(id)
            }
            for key in known.keys where current[key] == nil {
                let id = SyncID(kind, key)
                ledger[id] = nil
                if kind == .workspace { ledger.waiting[key] = nil }
                guard ledger.hasMerged else { continue }
                ledger.setDeletionDate(now.timeIntervalSince1970, of: id)
                deletions.append(id)
            }
        }
        guard !saves.isEmpty || !deletions.isEmpty else { return }
        persist()
        guard ledger.hasMerged else { return }
        transport?.cancel(saves + deletions)
        transport?.save(saves)
        transport?.delete(deletions)
    }

    private func sendEverythingUnsent() {
        var saves: [SyncID] = [], deletions: [SyncID] = []
        for kind in kinds {
            saves += (ledger.entries[kind] ?? [:]).filter(\.value.isDirty).map { SyncID(kind, $0.key) }
            deletions += (ledger.tombstones[kind] ?? [:]).keys.map { SyncID(kind, $0) }
        }
        transport?.save(saves)
        transport?.delete(deletions)
    }

    // MARK: - Answers from the transport

    /// The current version of an item that is about to be sent, or nil when it is gone.
    func outgoing(_ id: SyncID) -> RemoteItem? {
        guard let entry = ledger[id], let payload = payload(of: id) else { return nil }
        underWay[id] = entry.digest
        return RemoteItem(id: id, payload: payload, modified: entry.modified, system: entry.system)
    }

    /// The cloud has the version that was sent.
    func didSave(_ id: SyncID, system: Data?) {
        let sent = underWay.removeValue(forKey: id)
        guard var entry = ledger[id] else { return }
        // A visit hardly ever changes, and there can be thousands, so its notes aren't kept.
        entry.system = id.kind == .visit ? nil : system
        // It may have changed again in the meantime.
        if sent == entry.digest { entry.isDirty = false }
        ledger[id] = entry
        persist()
    }

    func didDelete(_ id: SyncID) {
        ledger.setDeletionDate(nil, of: id)
        persist()
    }

    /// The cloud doesn't have the item that was to be changed, so it has to be added.
    func isMissing(_ id: SyncID) {
        guard ledger[id] != nil else { return }
        ledger[id]?.system = nil
        persist()
        transport?.save([id])
    }

    /// Everything in the cloud is gone, but not because the user wanted that. Sends it all again.
    func sendAllAgain() {
        for kind in SyncKind.allCases {
            ledger.entries[kind] = ledger.entries[kind]?.mapValues {
                .init(digest: $0.digest, modified: $0.modified, isDirty: true, system: nil)
            }
        }
        ledger.tombstones = [:]
        ledger.hasMerged = true
        persist()
        sendEverythingUnsent()
    }

    func remember(engineState: Data?) {
        ledger.engineState = engineState
        persist()
    }

    func remember(account: String) {
        ledger.account = account
        persist()
    }

    // MARK: - Changes from other devices

    func receive(_ items: [RemoteItem], deleted: [SyncID] = []) {
        // First note what changed here, so it can be compared.
        scan()
        var accepted: [SyncKind: [RemoteItem]] = [:], removed: [SyncKind: Set<String>] = [:]

        for item in items where kinds.contains(item.id.kind) && isReadable(item) {
            let id = item.id
            if let deletion = ledger.deletionDate(of: id) {
                if id.kind == .visit || item.modified <= deletion { continue }
                ledger.setDeletionDate(nil, of: id)
                transport?.cancel([id])
            }
            if let entry = ledger[id], entry.isDirty {
                if isNewer(entry, than: item) {
                    // Ours goes out again, now as a change to the version that is there.
                    ledger[id]?.system = item.system
                    transport?.save([id])
                    continue
                }
                transport?.cancel([id])
            }
            if isOpen(id) {
                // Tabs shouldn't change under the user, so this waits until the workspace is closed.
                ledger.waiting[id.key] = item
                ledger[id]?.system = item.system
                ledger[id]?.isDirty = false
                continue
            }
            accepted[id.kind, default: []].append(item)
        }

        for id in deleted where kinds.contains(id.kind) {
            ledger.setDeletionDate(nil, of: id)
            guard let entry = ledger[id] else { continue }
            if entry.isDirty, id.kind != .visit {
                isMissing(id)
            } else {
                transport?.cancel([id])
                ledger.waiting[id.key] = nil
                removed[id.kind, default: []].insert(id.key)
            }
        }

        for kind in SyncKind.allCases {
            let items = accepted[kind] ?? [], gone = removed[kind] ?? []
            if !items.isEmpty || !gone.isEmpty { apply(kind, items, removing: gone) }
        }
        persist()
    }

    /// Everything in the cloud has arrived for the first time, so this device can add its own.
    func finishFirstMerge() {
        guard !ledger.hasMerged else { return }
        scan()
        let entries = ledger.entries[.bookmark] ?? [:]
        bookmarks.replaceAll(with: BookmarkTree.withoutCopies(bookmarks.root.children ?? []) {
            entries[$0.uuidString]?.isDirty != false
        })
        scan([.bookmark])
        ledger.hasMerged = true
        // From here on, what this device adds is newer than what one that has yet to join has.
        let now = Date.now.timeIntervalSince1970
        for kind in kinds {
            for (key, entry) in ledger.entries[kind] ?? [:] where entry.isDirty { ledger.entries[kind]?[key]?.modified = now }
        }
        persist()
        sendEverythingUnsent()
    }

    private func isNewer(_ entry: SyncLedger.Entry, than item: RemoteItem) -> Bool {
        if entry.modified != item.modified { return entry.modified > item.modified }
        // Both changed in the same instant. Any answer will do, if every device gives the same.
        return SyncCoding.digest(payload(of: item.id) ?? Data()) > SyncCoding.digest(item.payload)
    }

    private func isOpen(_ id: SyncID) -> Bool {
        id.kind == .workspace && UUID(uuidString: id.key).map { workspaces[$0] != nil && workspaces.holder(of: $0) != nil } == true
    }

    /// Brings in versions of workspaces that were open when they arrived.
    private func applyWaiting() {
        let ready = ledger.waiting.values.filter { !isOpen($0.id) }
        guard !ready.isEmpty else { return }
        ready.forEach { ledger.waiting[$0.id.key] = nil }
        receive(ready)
    }

    private func apply(_ kind: SyncKind, _ items: [RemoteItem], removing removed: Set<String>) {
        switch kind {
        case .bookmark:
            for item in items { ledger.bookmarks[item.id.key] = SyncCoding.decode(BookmarkRecord.self, from: item.payload) }
            // What was in a deleted folder but not deleted itself goes to the top level.
            removed.forEach { ledger.bookmarks[$0] = nil }
            bookmarks.replaceAll(with: BookmarkTree.build(ledger.bookmarks))
        case .visit:
            history.merge(items.compactMap { SyncCoding.decode(HistoryEntry.self, from: $0.payload) },
                          removing: Set(removed.compactMap(UUID.init(uuidString:))))
        case .workspace:
            workspaces.merge(items.compactMap { item in
                guard var workspace = SyncCoding.decode(Workspace.self, from: item.payload) else { return nil }
                workspace.selectedIndex = workspaces[workspace.id].map { min($0.selectedIndex, max(workspace.tabs.count - 1, 0)) } ?? 0
                return workspace
            })
            removed.compactMap(UUID.init(uuidString:)).forEach { workspaces.remove($0) }
        case .setting:
            settings.values = SyncedSettings.applying(
                Dictionary(items.map { ($0.id.key, $0.payload) }) { $1 }, removing: removed, to: settings.values
            )
        }

        // What is stored now is what both sides have, so it doesn't count as a change.
        let current = digests(of: kind)
        for item in items {
            ledger[item.id] = current[item.id.key].map {
                .init(digest: $0, modified: item.modified, isDirty: false, system: kind == .visit ? nil : item.system)
            }
        }
        for key in removed { ledger[SyncID(kind, key)] = nil }
    }

    /// Whether this version of Capri knows what to do with an item. Newer ones may add things.
    private func isReadable(_ item: RemoteItem) -> Bool {
        switch item.id.kind {
        case .bookmark:
            guard UUID(uuidString: item.id.key)?.uuidString == item.id.key,
                  let record = SyncCoding.decode(BookmarkRecord.self, from: item.payload) else { return false }
            return record.isFolder || record.url != nil
        case .visit: return SyncCoding.decode(HistoryEntry.self, from: item.payload)?.id.uuidString == item.id.key
        case .workspace: return SyncCoding.decode(Workspace.self, from: item.payload)?.id.uuidString == item.id.key
        case .setting: return SyncedSettings.keys.contains(item.id.key)
        }
    }

    // MARK: - What this device has

    /// A fingerprint of every item of a kind, by key.
    private func digests(of kind: SyncKind) -> [String: String] {
        switch kind {
        case .bookmark:
            ledger.bookmarks = BookmarkTree.flatten(bookmarks.root.children ?? [], previous: ledger.bookmarks)
            return ledger.bookmarks.mapValues { SyncCoding.digest(SyncCoding.encode($0)) }
        case .visit:
            // There can be many thousands of these, so they skip the detour through JSON.
            return Dictionary(uniqueKeysWithValues: history.entries.map { visit in
                let text = "\(visit.url.absoluteString)\n\(visit.title)\n\(Int(visit.visitedAt.timeIntervalSince1970))"
                return (visit.id.uuidString, SyncCoding.digest(text.utf8))
            })
        case .workspace:
            return Dictionary(uniqueKeysWithValues: workspaces.workspaces.map {
                ($0.id.uuidString, SyncCoding.digest(SyncCoding.encode($0.withoutSelection)))
            })
        case .setting:
            return SyncedSettings.values(in: settings.values).mapValues { SyncCoding.digest($0) }
        }
    }

    private func payload(of id: SyncID) -> Data? {
        switch id.kind {
        case .bookmark: return ledger.bookmarks[id.key].map(SyncCoding.encode)
        case .visit: return UUID(uuidString: id.key).flatMap { id in history.entries.first { $0.id == id } }.map(SyncCoding.encode)
        case .workspace: return UUID(uuidString: id.key).flatMap { workspaces[$0] }.map { SyncCoding.encode($0.withoutSelection) }
        case .setting: return SyncedSettings.values(in: settings.values)[id.key]
        }
    }

    // MARK: - Remembering

    /// Saves the ledger a moment later, and always after the stores. If Capri stopped in between,
    /// a ledger that knows more than the stores would take the difference for deletions. One that
    /// knows less only sends something again.
    private func persist() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            self.flushStores()
            self.file.save(self.ledger, after: .zero)
        }
    }

    /// Saves right away, when the app is about to quit.
    func flush() {
        saveTask?.cancel()
        flushStores()
        file.saveNow(ledger)
    }

    private func flushStores() {
        bookmarks.flush()
        history.flush()
        workspaces.flush()
        settings.flush()
    }
}

private extension Workspace {
    /// Which tab is selected is each device's own business.
    var withoutSelection: Workspace {
        var copy = self
        copy.selectedIndex = 0
        return copy
    }
}

/// The settings that sync. Left out are the ones about this device: website permissions, startup,
/// clearing history, updates and developer tools.
enum SyncedSettings {
    static let keys: Set<String> = [
        "appearance", "searchEngine", "newPage", "homepage", "blockTrackers", "blockAds", "globalPrivacyControl",
        "blockerExceptions", "httpsOnly", "fraudulentWebsiteWarnings", "enhancedSecurity", "blockPopups", "siteZoom", "readerStyle",
    ]

    /// Every synced setting that isn't at its default, each as JSON.
    static func values(in settings: BrowserSettings) -> [String: Data] {
        let current = object(settings), defaults = object(BrowserSettings())
        var result: [String: Data] = [:]
        for key in keys {
            guard let value = current[key].flatMap(json), value != defaults[key].flatMap(json) else { continue }
            result[key] = value
        }
        return result
    }

    static func applying(_ values: [String: Data], removing removed: Set<String>, to settings: BrowserSettings) -> BrowserSettings {
        var object = object(settings)
        for (key, data) in values where keys.contains(key) {
            object[key] = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        }
        // A missing setting is read as its default.
        for key in removed where keys.contains(key) { object[key] = nil }
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return settings }
        return SyncCoding.decode(BrowserSettings.self, from: data) ?? settings
    }

    private static func object(_ settings: BrowserSettings) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: SyncCoding.encode(settings))) as? [String: Any] ?? [:]
    }

    private static func json(_ value: Any) -> Data? {
        // Sets have no order of their own.
        let value = (value as? [String])?.sorted() ?? value
        return try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys])
    }
}
