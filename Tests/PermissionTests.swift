import WebKit
import XCTest

@MainActor
final class PermissionTests: CapriTestCase {

    private func site(_ address: String) -> SiteOrigin { SiteOrigin(URL(string: address))! }

    func testSiteAnswersSurviveReload() {
        let store = SettingsStore(folder: folder)
        store.values.setDecision(.allow, for: .camera, origin: site("https://Example.com:443"))
        store.values.setDecision(.deny, for: .location, origin: site("https://example.com"))
        store.values.defaultPermissions[.microphone] = .deny
        store.flush()

        let reloaded = SettingsStore(folder: folder).values
        XCTAssertEqual(reloaded, store.values)
        let example = site("https://example.com/page")
        XCTAssertEqual(reloaded.decision(for: .camera, origin: example), .allow)
        XCTAssertEqual(reloaded.decision(for: .location, origin: example), .deny)
        XCTAssertEqual(reloaded.decision(for: .microphone, origin: example), .deny)
        XCTAssertEqual(reloaded.decision(for: .notifications, origin: example), .ask)
    }

    func testAnswersBelongToOneOrigin() {
        var settings = BrowserSettings()
        settings.setDecision(.allow, for: .camera, origin: site("http://localhost:3000"))
        settings.setDecision(.allow, for: .camera, origin: site("https://example.com"))
        for other in ["http://localhost:8080", "https://localhost:3000", "http://localhost", "http://example.com",
                      "https://www.example.com", "https://example.com:8443"] {
            XCTAssertEqual(settings.decision(for: .camera, origin: site(other)), .ask, other)
        }
        XCTAssertEqual(settings.sites(with: .camera).map(\.origin.key), ["example.com", "http://localhost:3000"])
    }

    func testAnswersFromBefore071AreForHTTPS() throws {
        let data = Data(#"{"sitePermissions":{"example.com":{"camera":"allow"},"localhost":{"camera":"allow"}}}"#.utf8)
        let settings = try JSONDecoder().decode(BrowserSettings.self, from: data)
        XCTAssertEqual(settings.decision(for: .camera, origin: site("https://example.com")), .allow)
        XCTAssertEqual(settings.decision(for: .camera, origin: site("http://localhost:3000")), .ask)
    }

    func testOrigins() {
        for (address, key) in ["https://a.example/x?y": "a.example", "http://a.example:80": "http://a.example",
                               "https://[::1]:8443/": "[::1]:8443", "http://127.0.0.1:3000": "http://127.0.0.1:3000"] {
            XCTAssertEqual(site(address).key, key)
            XCTAssertEqual(SiteOrigin(key: key), site(address), "A key reads back as the same site")
        }
        XCTAssertNil(SiteOrigin(URL(string: "about:blank")))
        for address in ["https://a.example", "http://localhost:3000", "http://127.0.0.1", "http://[::1]:1"] {
            XCTAssertTrue(site(address).isTrustworthy, address)
        }
        for address in ["http://a.example", "http://127.0.0.1.example.com", "http://127.example", "http://192.168.1.1"] {
            XCTAssertFalse(site(address).isTrustworthy, address)
        }
    }

    func testForgettingTheLastAnswerForgetsTheSite() {
        var settings = BrowserSettings()
        settings.setDecision(.allow, for: .camera, origin: site("https://example.com"))
        settings.setDecision(nil, for: .camera, origin: site("https://example.com"))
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
            PermissionPolicy.evaluate(origin: self.site("https://example.com:8443"), kinds: [.camera, .microphone], isPrivate: isPrivate) {
                answers.append($0)
            }
        }
        let request = ask(false)
        XCTAssertEqual(request?.host, "example.com:8443")
        request?.answer(true, remember: true)
        request?.answer(false, remember: true)
        XCTAssertNil(ask(false))
        XCTAssertEqual(answers, [true, true])
        XCTAssertNotNil(ask(true), "Private windows always ask")
    }

    func testPrivateWindowsRespectGlobalRefusals() {
        var settings = BrowserSettings()
        settings.setDecision(.allow, for: .notifications, origin: site("https://example.com"))
        XCTAssertEqual(settings.privateDecision(for: .notifications), .ask)
        settings.allowNotifications = false
        XCTAssertEqual(settings.privateDecision(for: .notifications), .deny)
        XCTAssertEqual(settings.decision(for: .notifications, origin: site("https://example.com")), .deny)
        settings.defaultPermissions[.camera] = .deny
        XCTAssertEqual(settings.privateDecision(for: .camera), .deny)
        settings.defaultPermissions[.camera] = .allow
        XCTAssertEqual(settings.privateDecision(for: .camera), .ask)
    }

    func testPageScriptHidesSavedAnswersFromPrivateWindows() {
        var settings = BrowserSettings()
        settings.setDecision(.allow, for: .notifications, origin: site("https://known.example"))
        XCTAssertTrue(WebNotifications.userScript(for: settings, isPrivate: false).source.contains("known.example"))
        XCTAssertFalse(WebNotifications.userScript(for: settings, isPrivate: true).source.contains("known.example"))
    }
}
