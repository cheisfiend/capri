import XCTest
@testable import Capri

@MainActor
final class SidePanelTests: XCTestCase {
    private let width: CGFloat = 288
    private func move(_ panel: SidePanelController, to x: CGFloat) { panel.pointerMoved(to: CGPoint(x: x, y: 100), panelWidth: width) }
    private func pause(_ seconds: TimeInterval) async throws { try await Task.sleep(for: .seconds(seconds)) }

    func testTheEdgeOpensThePanelAndMovingAwayClosesIt() async throws {
        let panel = SidePanelController()
        move(panel, to: 200)
        XCTAssertFalse(panel.isVisible, "Only the edge opens it")
        move(panel, to: 5)
        XCTAssertTrue(panel.isVisible)
        move(panel, to: width + SidePanelController.hideMargin - 1)
        try await pause(SidePanelController.hideDelay + 0.2)
        XCTAssertTrue(panel.isVisible, "Still near it")
        move(panel, to: 600)
        XCTAssertTrue(panel.isVisible, "Not right away")
        try await pause(SidePanelController.hideDelay + 0.2)
        XCTAssertFalse(panel.isVisible)
    }

    func testComingBackInTimeKeepsItOpen() async throws {
        let panel = SidePanelController()
        move(panel, to: 0)
        panel.pointerExitedWindow()
        move(panel, to: 100)
        try await pause(SidePanelController.hideDelay + 0.2)
        XCTAssertTrue(panel.isVisible)
    }

    func testPinningTypingAndEmptyTabsHoldItOpen() async throws {
        let panel = SidePanelController()
        panel.togglePinned()
        move(panel, to: 900)
        try await pause(SidePanelController.hideDelay + 0.2)
        XCTAssertTrue(panel.isVisible)
        panel.togglePinned()
        XCTAssertFalse(panel.isVisible)

        panel.setShowingBlankTab(true)
        XCTAssertTrue(panel.isVisible)
        panel.setShowingBlankTab(false)
        XCTAssertFalse(panel.isVisible)

        panel.reveal()
        panel.setEditingAddress(true)
        move(panel, to: 900)
        try await pause(SidePanelController.hideDelay + 0.2)
        XCTAssertTrue(panel.isVisible)
        panel.setEditingAddress(false)
        try await pause(SidePanelController.hideDelay + 0.2)
        XCTAssertFalse(panel.isVisible)
    }
}
