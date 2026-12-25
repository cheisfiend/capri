import XCTest

/// A cloud in memory. It refuses a change that isn't based on the newest version, as CloudKit does.
@MainActor
private final class FakeCloud {
    struct Record { var item: RemoteItem; var version: Int }
    var records: [SyncID: Record] = [:]
    /// Everything that happened, for devices to catch up with.
    var log: [SyncID] = []
}

/// One device with its own stores.
@MainActor
private final class Device: SyncTransport {
    let bookmarks: BookmarkStore, history: HistoryStore, workspaces: WorkspaceStore, settings: SettingsStore
    let coordinator: SyncCoordinator
    private let cloud: FakeCloud
    private var seen = 0
    var saves: [SyncID] = [], deletions: [SyncID] = []
    var saveCount = 0

    init(_ cloud: FakeCloud, folder: URL) {
        self.cloud = cloud
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        bookmarks = BookmarkStore(folder: folder)
        history = HistoryStore(folder: folder)
        workspaces = WorkspaceStore(folder: folder)
        settings = SettingsStore(folder: folder)
        coordinator = SyncCoordinator(bookmarks: bookmarks, history: history, workspaces: workspaces, settings: settings, folder: folder)
        coordinator.transport = self
    }

    func save(_ ids: [SyncID]) { saves += ids.filter { !saves.contains($0) } }
    func delete(_ ids: [SyncID]) { deletions += ids.filter { !deletions.contains($0) } }
    func cancel(_ ids: [SyncID]) {
        saves.removeAll(where: ids.contains)
        deletions.removeAll(where: ids.contains)
    }

    func fetch() {
        let changed = Set(cloud.log[seen...])
        seen = cloud.log.count
        coordinator.receive(changed.compactMap { cloud.records[$0]?.item }, deleted: changed.filter { cloud.records[$0] == nil })
        coordinator.finishFirstMerge()
    }

    func send() {
        while !saves.isEmpty || !deletions.isEmpty {
            let (saving, deleting) = (saves, deletions)
            (saves, deletions) = ([], [])
            for id in saving {
                guard var item = coordinator.outgoing(id) else { continue }
                saveCount += 1
                let based = item.system.map { Int(String(decoding: $0, as: UTF8.self))! }
                if let current = cloud.records[id], current.version != based {
                    coordinator.receive([current.item])
                    continue
                }
                if cloud.records[id] == nil, based != nil {
                    coordinator.isMissing(id)
                    continue
                }
                cloud.log.append(id)
                item.system = Data("\(cloud.log.count)".utf8)
                cloud.records[id] = .init(item: item, version: cloud.log.count)
                coordinator.didSave(id, system: item.system)
            }
            for id in deleting {
                if cloud.records.removeValue(forKey: id) != nil { cloud.log.append(id) }
                coordinator.didDelete(id)
            }
        }
    }

    func sync() {
        coordinator.scan()
        fetch()
        send()
    }

    var outline: [String] {
        func lines(_ node: BookmarkNode) -> [String] {
            (node.children ?? []).flatMap { child in [child.title] + lines(child).map { "\(child.title)/\($0)" } }
        }
        return lines(bookmarks.root)
    }
}

@MainActor
final class SyncTests: CapriTestCase {
    private let cloud = FakeCloud()
    private func url(_ name: String) -> URL { URL(string: "https://\(name).example/")! }

    private func devices() -> (Device, Device) {
        (Device(cloud, folder: folder.appendingPathComponent("a")), Device(cloud, folder: folder.appendingPathComponent("b")))
    }

    private func settle(_ devices: Device...) { for _ in 0..<3 { devices.forEach { $0.sync() } } }

    func testEverythingReachesTheOtherDevice() {
        let (a, b) = devices()
        let work = a.bookmarks.addFolder(title: "Work")
        a.bookmarks.addBookmark(title: "One", url: url("one"), tags: ["t"], to: work)
        a.bookmarks.addBookmark(title: "Two", url: url("two"))
        a.history.recordVisit(url: url("one"), title: "One")
        a.workspaces.add(name: "Trip", tabs: [SavedTab(url: url("one"), title: "One")])
        a.settings.values.appearance = .dark
        a.settings.values.setZoom(1.5, on: "one.example")
        settle(a, b)

        XCTAssertEqual(b.bookmarks.root.children, a.bookmarks.root.children)
        XCTAssertEqual(b.outline, ["Work", "Work/One", "Two"])
        XCTAssertEqual(b.history.entries.map(\.url), [url("one")])
        XCTAssertEqual(b.workspaces.workspaces.map(\.name), ["Trip"])
        XCTAssertEqual(b.settings.values.appearance, .dark)
        XCTAssertEqual(b.settings.values.zoom(on: "one.example"), 1.5)
        // With nothing new, nothing is sent.
        let count = a.saveCount + b.saveCount
        settle(a, b)
        XCTAssertEqual(a.saveCount + b.saveCount, count)
    }

    func testFirstSyncJoinsTwoCollectionsWithoutCopies() {
        let (a, b) = devices()
        for (device, own) in [(a, "A"), (b, "B")] {
            let news = device.bookmarks.addFolder(title: "News")
            device.bookmarks.addBookmark(title: "Same", url: url("same"), to: news)
            device.bookmarks.addBookmark(title: own, url: url(own), to: news)
        }
        a.settings.values.searchEngine = SearchEngine.allCases.last!
        b.settings.values.searchEngine = SearchEngine.allCases.dropLast().last!
        settle(a, b)
        XCTAssertEqual(Set(a.outline), ["News", "News/Same", "News/A", "News/B"])
        XCTAssertEqual(a.outline.count, 4)
        XCTAssertEqual(a.bookmarks.root.children, b.bookmarks.root.children)
        XCTAssertEqual(b.settings.values.searchEngine, SearchEngine.allCases.last!, "Settings already in the cloud win the first time")
    }

    func testLaterChangeWinsOnBothDevices() {
        let (a, b) = devices()
        let id = a.bookmarks.addBookmark(title: "Old", url: url("x"))
        settle(a, b)
        a.bookmarks.rename(id, to: "From A")
        a.coordinator.scan(now: .now.addingTimeInterval(20))
        b.bookmarks.rename(id, to: "From B")
        b.coordinator.scan(now: .now.addingTimeInterval(10))
        settle(b, a)
        XCTAssertEqual(a.outline, ["From A"])
        XCTAssertEqual(b.outline, ["From A"])
    }

    func testChangesToDifferentThingsBothStay() {
        let (a, b) = devices()
        let ids = ["1", "2", "3"].map { a.bookmarks.addBookmark(title: $0, url: url($0)) }
        settle(a, b)
        a.bookmarks.rename(ids[0], to: "1!")
        b.bookmarks.move(ids[2], to: b.bookmarks.root.id, at: 0)
        b.settings.values.blockAds.toggle()
        a.settings.values.appearance = .light
        settle(a, b)
        XCTAssertEqual(a.outline, ["3", "1!", "2"])
        XCTAssertEqual(b.outline, a.outline)
        XCTAssertEqual(a.settings.values.blockAds, b.settings.values.blockAds)
        XCTAssertEqual(b.settings.values.appearance, .light)
    }

    func testDeletionsTravelButAChangeSavesABookmark() {
        let (a, b) = devices()
        let gone = a.bookmarks.addBookmark(title: "Gone", url: url("gone"))
        let kept = a.bookmarks.addBookmark(title: "Kept", url: url("kept"))
        a.history.recordVisit(url: url("secret"), title: "Secret")
        a.settings.values.appearance = .dark
        settle(a, b)
        a.bookmarks.delete([gone, kept])
        a.history.clear(since: nil)
        a.settings.values.appearance = .system
        b.bookmarks.rename(kept, to: "Kept!")
        b.history.updateTitle("Changed", for: b.history.entries[0].id)
        settle(a, b)
        XCTAssertEqual(a.outline, ["Kept!"])
        XCTAssertEqual(b.outline, ["Kept!"])
        XCTAssertTrue(a.history.entries.isEmpty)
        XCTAssertTrue(b.history.entries.isEmpty, "Cleared history never comes back")
        XCTAssertEqual(b.settings.values.appearance, .system)
    }

    func testDeletedFolderKeepsWhatAnotherDeviceAdded() {
        let (a, b) = devices()
        let folder = a.bookmarks.addFolder(title: "Folder")
        settle(a, b)
        a.bookmarks.delete([folder])
        b.bookmarks.addBookmark(title: "New", url: url("new"), to: folder)
        settle(a, b)
        XCTAssertEqual(a.outline, ["New"])
        XCTAssertEqual(b.outline, ["New"])
    }

    func testFoldersMovedIntoEachOtherStayReachable() {
        let (a, b) = devices()
        let one = a.bookmarks.addFolder(title: "One"), two = a.bookmarks.addFolder(title: "Two")
        settle(a, b)
        a.bookmarks.move(one, to: two)
        b.bookmarks.move(two, to: one)
        settle(a, b)
        XCTAssertEqual(a.outline.count, 2)
        XCTAssertEqual(a.outline, b.outline)
    }

    func testAnOpenWorkspaceWaitsUntilItIsClosed() async {
        let (a, b) = devices()
        let id = a.workspaces.add(name: "Trip", tabs: [SavedTab(url: url("1"), title: "1")]).id
        settle(a, b)
        let window = TabStore()
        b.coordinator.start()
        b.workspaces.setHolder(window, of: id)
        a.workspaces.update(id, tabs: [SavedTab(url: url("2"), title: "2")], selectedIndex: 0)
        settle(a, b)
        XCTAssertEqual(b.workspaces[id]?.tabs.map(\.title), ["1"])
        XCTAssertEqual(a.workspaces[id]?.tabs.map(\.title), ["2"], "The old tabs aren't sent back")
        b.workspaces.setHolder(nil, of: id)
        await wait("the waiting version") { b.workspaces[id]?.tabs.map(\.title) == ["2"] }
        b.coordinator.stop()
    }

    func testClearingHistoryOnQuitStaysOnThatDevice() {
        let (a, b) = devices()
        a.history.recordVisit(url: url("one"), title: "One")
        settle(a, b)
        b.settings.values.clearHistoryOnQuit = true
        settle(a, b)
        b.history.clear(since: nil)
        settle(a, b)
        b.settings.values.clearHistoryOnQuit = false
        settle(a, b)
        XCTAssertEqual(a.history.entries.count, 1)
    }

    func testChangesMadeWhileCapriWasClosedOrSyncWasOff() {
        let (a, b) = devices()
        let id = a.bookmarks.addBookmark(title: "One", url: url("one"))
        a.bookmarks.addBookmark(title: "Two", url: url("two"))
        settle(a, b)
        a.coordinator.flush()

        let again = Device(cloud, folder: folder.appendingPathComponent("a"))
        XCTAssertTrue(again.coordinator.ledger.hasMerged)
        again.bookmarks.delete([id])
        settle(again, b)
        XCTAssertEqual(b.outline, ["Two"])
    }

    func testALostFileDoesNotDeleteEverythingElsewhere() throws {
        let (a, b) = devices()
        a.bookmarks.addBookmark(title: "One", url: url("one"))
        settle(a, b)
        a.coordinator.flush()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("a/Bookmarks.json"))

        let again = Device(cloud, folder: folder.appendingPathComponent("a"))
        settle(again, b)
        XCTAssertEqual(again.outline, ["One"])
        XCTAssertEqual(b.outline, ["One"])
    }

    func testAnEmptiedCloudIsFilledAgain() {
        let (a, b) = devices()
        a.bookmarks.addBookmark(title: "One", url: url("one"))
        settle(a, b)
        cloud.records = [:]
        cloud.log = []
        a.coordinator.sendAllAgain()
        a.send()
        XCTAssertEqual(cloud.records.count, 1)
    }

    func testUnknownItemsAreLeftAlone() {
        let (a, _) = devices()
        a.coordinator.receive([
            RemoteItem(id: SyncID(.setting, "sitePermissions"), payload: Data("{}".utf8), modified: 1),
            RemoteItem(id: SyncID(.bookmark, "not-an-id"), payload: Data("{}".utf8), modified: 1),
            RemoteItem(id: SyncID(.workspace, UUID().uuidString), payload: Data("nonsense".utf8), modified: 1),
        ])
        XCTAssertEqual(a.outline, [])
        XCTAssertTrue(a.workspaces.workspaces.isEmpty)
        XCTAssertEqual(a.settings.values, BrowserSettings())
    }

    func testMovingOneItemChangesOneNumber() {
        XCTAssertEqual(BookmarkTree.positions(for: [nil, nil, nil], keys: ["a", "b", "c"]), [1, 2, 3])
        XCTAssertEqual(BookmarkTree.positions(for: [3, 1, 2], keys: ["c", "a", "b"]), [0, 1, 2])
        XCTAssertEqual(BookmarkTree.positions(for: [1, nil, 2], keys: ["a", "b", "c"]), [1, 1.5, 2])
        XCTAssertEqual(BookmarkTree.positions(for: [1, nil, 1], keys: ["a", "b", "c"]), [1, 2, 3], "Numbers again when there is no room")
    }

    func testWithoutICloudNothingStarts() {
        let sync = CloudSync(container: nil)
        SettingsStore.shared.values.syncEnabled = true
        sync.start()
        XCTAssertFalse(sync.isAvailable)
        XCTAssertFalse(sync.isOn)
        XCTAssertEqual(sync.status, .unavailable)
    }
}
