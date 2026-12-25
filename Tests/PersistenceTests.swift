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

    func testSaveNowWinsOverAWaitingSave() async throws {
        let store = JSONFileStore<Int>(name: "Number", folder: folder)
        store.save(1, after: .milliseconds(20))
        store.saveNow(2)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(store.load(), 2)
    }
}
