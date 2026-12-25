import WebKit
import XCTest

@MainActor
final class PermissionTests: CapriTestCase {

    func testSiteAnswersSurviveReloadAndIgnoreWWW() {
        let store = SettingsStore(folder: folder)
        store.values.setDecision(.allow, for: .camera, host: "WWW.Example.com")
        store.values.setDecision(.deny, for: .location, host: "example.com")
        store.values.defaultPermissions[.microphone] = .deny
        store.flush()

        let reloaded = SettingsStore(folder: folder).values
        XCTAssertEqual(reloaded, store.values)
        XCTAssertEqual(reloaded.decision(for: .camera, host: "example.com"), .allow)
        XCTAssertEqual(reloaded.decision(for: .location, host: "www.example.com"), .deny)
        XCTAssertEqual(reloaded.decision(for: .microphone, host: "example.com"), .deny)
        XCTAssertEqual(reloaded.decision(for: .notifications, host: "example.com"), .ask)
    }

    func testForgettingTheLastAnswerForgetsTheSite() {
        var settings = BrowserSettings()
        settings.setDecision(.allow, for: .camera, host: "example.com")
        settings.setDecision(nil, for: .camera, host: "example.com")
        XCTAssertTrue(settings.sitePermissions.isEmpty)
    }

    func testSettingsFromAnOlderVersionKeepTheirValues() throws {
        let data = Data(#"{"homepage":"example.com","httpsOnly":false,"newPage":"somethingNew"}"#.utf8)
        let settings = try JSONDecoder().decode(BrowserSettings.self, from: data)
        XCTAssertEqual(settings.homepage, "example.com")
        XCTAssertFalse(settings.httpsOnly)
        XCTAssertEqual(settings.newPage, .startPage)
        XCTAssertTrue(settings.blockAds)
    }

    func testRememberedAnswerIsSavedOnceAndNotAskedAgain() {
        var answers: [Bool] = []
        let ask = { (isPrivate: Bool) in
            PermissionPolicy.evaluate(host: "www.example.com", kinds: [.camera, .microphone], isPrivate: isPrivate) {
                answers.append($0)
            }
        }
        let request = ask(false)
        XCTAssertEqual(request?.host, "example.com")
        request?.answer(true, remember: true)
        request?.answer(false, remember: true)
        XCTAssertNil(ask(false))
        XCTAssertEqual(answers, [true, true])
        XCTAssertNotNil(ask(true), "Private windows always ask")
    }

    func testPrivateWindowsRespectGlobalRefusals() {
        var settings = BrowserSettings()
        settings.setDecision(.allow, for: .notifications, host: "example.com")
        XCTAssertEqual(settings.privateDecision(for: .notifications), .ask)
        settings.allowNotifications = false
        XCTAssertEqual(settings.privateDecision(for: .notifications), .deny)
        XCTAssertEqual(settings.decision(for: .notifications, host: "example.com"), .deny)
        settings.defaultPermissions[.camera] = .deny
        XCTAssertEqual(settings.privateDecision(for: .camera), .deny)
        settings.defaultPermissions[.camera] = .allow
        XCTAssertEqual(settings.privateDecision(for: .camera), .ask)
    }

    func testPageScriptHidesSavedAnswersFromPrivateWindows() {
        var settings = BrowserSettings()
        settings.setDecision(.allow, for: .notifications, host: "known.example")
        XCTAssertTrue(WebNotifications.userScript(for: settings, isPrivate: false).source.contains("known.example"))
        XCTAssertFalse(WebNotifications.userScript(for: settings, isPrivate: true).source.contains("known.example"))
    }
}
