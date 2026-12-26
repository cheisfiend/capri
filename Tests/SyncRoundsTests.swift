import XCTest

final class SyncRoundsTests: XCTestCase {
    private let item = SyncID(name: "bookmark.\(UUID().uuidString)")

    func testAFailureOutlivesTheEndOfItsRound() {
        var rounds = SyncRounds()
        rounds.begin(.send)
        rounds.fail(.send, "Offline")
        rounds.end(.send)
        XCTAssertEqual(rounds.problem, "Offline")

        // Getting changes says nothing about sending them.
        rounds.begin(.fetch)
        rounds.end(.fetch)
        XCTAssertEqual(rounds.problem, "Offline")

        rounds.begin(.send)
        XCTAssertEqual(rounds.problem, "Offline", "Not over yet")
        rounds.end(.send)
        XCTAssertNil(rounds.problem)
    }

    func testARefusedItemCountsUntilItIsSaved() throws {
        let item = try XCTUnwrap(self.item)
        var rounds = SyncRounds()
        rounds.begin(.send)
        rounds.refused(item, "Full")
        rounds.end(.send)
        rounds.begin(.send)
        rounds.end(.send)
        XCTAssertEqual(rounds.problem, "Full")
        XCTAssertEqual(Array(rounds.unsaved.keys), [item], "So it is sent again")
        rounds.settled(item)
        XCTAssertNil(rounds.problem)
    }
}
