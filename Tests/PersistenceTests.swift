import XCTest

@MainActor
final class PersistenceTests: CapriTestCase {

    func testDamagedFileIsKeptAside() throws {
        let store = JSONFileStore<[String]>(name: "List", folder: folder)
        try Data("[\"precious\", ".utf8).write(to: store.fileURL)

        XCTAssertNil(store.load())
        store.saveNow(["new"])

        XCTAssertEqual(store.load(), ["new"])
        XCTAssertEqual(store.damagedCopies.count, 1)
        XCTAssertEqual(try String(contentsOf: store.damagedCopies[0], encoding: .utf8), "[\"precious\", ")
        store.removeDamagedCopies()
        XCTAssertTrue(store.damagedCopies.isEmpty)
    }

    func testMissingFileIsNotDamaged() {
        let store = JSONFileStore<[String]>(name: "Missing", folder: folder)
        XCTAssertNil(store.load())
        XCTAssertTrue(store.damagedCopies.isEmpty)
    }

    func testManySavesWriteTheLastValue() async {
        let store = JSONFileStore<Int>(name: "Number", folder: folder)
        for number in 1...50 { store.save(number, after: .milliseconds(30)) }
        XCTAssertNil(store.load(), "Nothing should be written yet")
        await wait("the write") { store.load() == 50 }
    }

    func testQuittingWritesWaitingSaves() {
        let store = JSONFileStore<Int>(name: "Number", folder: folder)
        store.save(7, after: .seconds(60))
        PendingSaves.flushAll()
        XCTAssertEqual(store.load(), 7)
    }

    func testSteadyChangesAreStillSaved() async {
        let store = JSONFileStore<Int>(name: "Number", folder: folder)
        let start = Date.now
        var number = 0
        while store.load() == nil, Date.now.timeIntervalSince(start) < 9 {
            number += 1
            store.save(number, after: .seconds(1))
            try? await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNotNil(store.load())
        PendingSaves.flushAll()
        XCTAssertEqual(store.load(), number)
    }

    func testDamagedBookmarksComeBackFromTheBackup() throws {
        let store = BookmarkStore(folder: folder)
        store.addBookmark(title: "Kept", url: URL(string: "https://example.com")!)
        store.flush()
        // Every start keeps the file as it found it.
        BookmarkStore(folder: folder).flush()
        let file = try XCTUnwrap(folder).appendingPathComponent("Bookmarks.json")
        try Data("{".utf8).write(to: file)

        while StorageProblems.shared.current != nil { StorageProblems.shared.dismiss() }
        let restored = BookmarkStore(folder: folder)
        XCTAssertEqual(restored.allBookmarks.map(\.title), ["Kept"])
        XCTAssertFalse(restored.wasLoaded, "So sync doesn't take what is missing for deleted")
        guard case .damaged("Bookmarks", let copy, true) = StorageProblems.shared.current else {
            return XCTFail("\(String(describing: StorageProblems.shared.current))")
        }
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "{")
        StorageProblems.shared.dismiss()
        XCTAssertNil(StorageProblems.shared.current)
    }

    func testAFailedSaveIsReportedOnce() throws {
        while StorageProblems.shared.current != nil { StorageProblems.shared.dismiss() }
        let store = JSONFileStore<Int>(name: "Number", folder: folder.appendingPathComponent("gone"))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("gone"))
        store.saveNow(1)
        guard case .notSaved("Number", _) = StorageProblems.shared.current else { return XCTFail("No problem reported") }
        StorageProblems.shared.dismiss()
        store.saveNow(2)
        XCTAssertNil(StorageProblems.shared.current)
    }

    func testSaveNowWinsOverAWaitingSave() async throws {
        let store = JSONFileStore<Int>(name: "Number", folder: folder)
        store.save(1, after: .milliseconds(20))
        store.saveNow(2)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(store.load(), 2)
    }
}
