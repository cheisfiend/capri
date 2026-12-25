import XCTest

final class PaletteCommandTests: XCTestCase {
    private let command = PaletteCommand(title: "New Private Window", symbol: "hand.raised", keywords: "incognito") {}

    func testEveryWordHasToStartAWord() {
        XCTAssertEqual(command.match("priv"), .title)
        XCTAssertEqual(command.match("window NEW"), .title)
        XCTAssertEqual(command.match("incog"), .keywords)
        XCTAssertEqual(command.match("new incog"), .keywords)
        XCTAssertNil(command.match("rivate"))
        XCTAssertNil(command.match("new tab"))
        XCTAssertNil(command.match("  "))
    }
}
