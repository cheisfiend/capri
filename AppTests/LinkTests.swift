import AppKit
import XCTest
@testable import Capri

@MainActor
final class LinkTests: CapriTestCase {
    private var windows: [NSWindow] = []

    private func makeState(isPrivate: Bool = false) -> BrowserWindowState {
        let state = BrowserWindowState(isPrivate: isPrivate)
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        state.attach(to: window)
        windows.append(window)
        return state
    }

    override func tearDown() async throws {
        windows.forEach { $0.close() }
        windows = []
        try await super.tearDown()
    }

    // MARK: Links from other apps

    func testLinksGoToANormalWindow() {
        let router = LinkRouter(), hidden = makeState(isPrivate: true), normal = makeState()
        router.register(hidden)
        router.register(normal)
        let page = URL(string: "https://capri.invalid/a")!
        router.open([page, URL(string: "file:///etc/hosts")!, URL(string: "javascript:alert(1)")!])
        XCTAssertEqual(normal.tabs.tabs.map(\.url), [page], "The empty tab takes the link, and only web links count")
        XCTAssertEqual(hidden.tabs.tabs.map(\.url), [nil])
    }

    // MARK: Links to other apps

    private func opener(answer: NSApplication.ModalResponse?) -> (ExternalLinkOpener, () -> (opened: [String], asked: [String])) {
        let opener = ExternalLinkOpener()
        var opened: [String] = [], asked: [String] = []
        opener.appForURL = { _ in URL(fileURLWithPath: "/System/Applications/Mail.app") }
        opener.openURL = { opened.append($0.absoluteString) }
        opener.ask = { alert, _, reply in
            asked.append(alert.informativeText)
            if let answer { reply(answer) }
        }
        return (opener, { (opened, asked) })
    }

    func testOnlyClicksOnTrustedLinksOpenWithoutAsking() {
        let window = NSWindow(), (opener, result) = opener(answer: .alertSecondButtonReturn)
        let mail = URL(string: "mailto:a@example.com")!, other = URL(string: "zoommtg://join")!
        opener.open(mail, from: .page(host: "a.example", isClick: true), in: window)
        XCTAssertEqual(result().opened, [mail.absoluteString])
        opener.open(mail, from: .page(host: "a.example", isClick: false), in: window)
        opener.open(other, from: .page(host: nil, isClick: true), in: window)
        XCTAssertEqual(result().opened.count, 1)
        XCTAssertEqual(result().asked, ["a.example wants to open another app.", "A page wants to open another app."])
        opener.open(other, from: .user, in: window)
        XCTAssertEqual(result().opened.last, other.absoluteString)
        XCTAssertEqual(result().asked.count, 2)
    }

    func testAPageCantPileUpQuestions() {
        let window = NSWindow(), (opener, result) = opener(answer: nil)
        for _ in 0..<3 { opener.open(URL(string: "zoommtg://join")!, from: .page(host: "a.example", isClick: false), in: window) }
        XCTAssertEqual(result().asked.count, 1)
    }
}
