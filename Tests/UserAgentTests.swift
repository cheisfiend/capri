import XCTest

final class UserAgentTests: XCTestCase {
    private func system(_ major: Int, _ minor: Int) -> OperatingSystemVersion { .init(majorVersion: major, minorVersion: minor, patchVersion: 1) }

    func testTheInstalledSafariDecides() {
        XCTAssertEqual(UserAgent.applicationName(safari: "26.1", system: system(14, 7)), "Version/26.1 Safari/605.1.15")
        XCTAssertEqual(UserAgent.version(safari: "18.5.1", system: system(15, 5)), "18.5")
        XCTAssertEqual(UserAgent.version(safari: "27", system: system(27, 0)), "27.0")
    }

    func testWithoutSafariTheSystemDecides() {
        for (major, minor, version) in [(14, 0, "17.0"), (14, 8, "17.6"), (15, 3, "18.3"), (15, 7, "18.6"), (26, 4, "26.4"), (27, 3, "27.3")] {
            XCTAssertEqual(UserAgent.version(safari: nil, system: system(major, minor)), version)
            XCTAssertEqual(UserAgent.version(safari: "unknown", system: system(major, minor)), version)
        }
    }

    func testTheFormatOnThisMac() throws {
        XCTAssertNotNil(try /Version\/\d+\.\d+ Safari\/605\.1\.15/.wholeMatch(in: UserAgent.applicationName))
    }
}
