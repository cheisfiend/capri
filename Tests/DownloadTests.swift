import WebKit
import XCTest

@MainActor
final class DownloadTests: CapriTestCase {

    private func makeTab(_ manager: DownloadManager) -> BrowserTab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = BrowserTab(configuration: configuration, isPrivate: true)
        tab.downloads = manager
        return tab
    }

    func testNames() {
        XCTAssertEqual(DownloadManager.safeName("report.pdf"), "report.pdf")
        XCTAssertEqual(DownloadManager.safeName("../../.zshrc"), "-..-.zshrc")
        XCTAssertEqual(DownloadManager.safeName(".hidden"), "hidden")
        XCTAssertEqual(DownloadManager.safeName("a:b\\c\u{0}"), "a-b-c-")
        XCTAssertEqual(DownloadManager.safeName("..."), "Download")
    }

    func testTakenNamesGetANumber() {
        let taken: Set<String> = ["a.tar", "a 2.tar", "README"]
        func free(_ name: String) -> String {
            DownloadManager.freeURL(for: name, in: folder) { taken.contains($0.lastPathComponent) }.lastPathComponent
        }
        XCTAssertEqual(free("a.tar"), "a 3.tar")
        XCTAssertEqual(free("README"), "README 2")
        XCTAssertEqual(free("new.txt"), "new.txt")
    }

    func testAttachmentsAndUnknownTypesAreSavedWithoutOverwriting() async throws {
        let server = try await TestServer(pages: [
            "/page": .init(body: "<title>Page</title>"),
            "/file": .init(body: "hello", headers: ["Content-Type": "text/plain", "Content-Disposition": "attachment; filename=\"note.txt\""]),
            "/data.bin": .init(body: "binary", headers: ["Content-Type": "application/octet-stream"]),
        ])
        let manager = DownloadManager(folder: folder)
        let tab = makeTab(manager)
        tab.load(server.url("/page"))
        await wait("the page") { tab.title == "Page" && !tab.isLoading }

        for (count, path) in ["/file", "/file", "/data.bin"].enumerated() {
            tab.load(server.url(path))
            await wait("download \(count)") { manager.items.count == count + 1 && manager.runningCount == 0 }
        }

        XCTAssertEqual(manager.items.map(\.fileName), ["data.bin", "note 2.txt", "note.txt"])
        XCTAssertTrue(manager.items.allSatisfy { $0.state == .finished })
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("note 2.txt"), encoding: .utf8), "hello")
        let quarantine = try folder.appendingPathComponent("note.txt").resourceValues(forKeys: [.quarantinePropertiesKey])
        XCTAssertNotNil(quarantine.quarantineProperties)
        XCTAssertNil(tab.loadError)
        XCTAssertEqual(tab.title, "Page", "The page stays while a file downloads")

        manager.clearFinished()
        XCTAssertTrue(manager.items.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("note.txt").path))
    }

    func testAFolderThatIsOffLimitsFailsWithAReason() async throws {
        let server = try await TestServer(pages: [
            "/data.bin": .init(body: "binary", headers: ["Content-Type": "application/octet-stream"]),
        ])
        let closed = folder.appendingPathComponent("closed")
        try FileManager.default.createDirectory(at: closed, withIntermediateDirectories: true, attributes: [.posixPermissions: 0])
        let manager = DownloadManager(folder: closed)
        let tab = makeTab(manager)
        tab.load(server.url("/data.bin"))
        await wait("the download to fail") { manager.items.count == 1 && manager.runningCount == 0 }
        guard case .failed(let reason) = manager.items[0].state else { return XCTFail("\(manager.items[0].state)") }
        XCTAssertTrue(reason.contains("Downloads folder"), reason)
    }

    func testDownloadLinksAndCancelling() async throws {
        let server = try await TestServer(pages: [
            "/page": .init(body: "<title>Page</title><a id=a href='/slow.txt' download='mine.txt'>x</a>"),
            "/slow.txt": .init(body: "late", headers: ["Content-Type": "text/plain"], delay: 1),
        ])
        let manager = DownloadManager(folder: folder)
        let tab = makeTab(manager)
        tab.load(server.url("/page"))
        await wait("the page") { tab.title == "Page" && !tab.isLoading }
        _ = try await tab.webView.evaluateJavaScript("document.getElementById('a').click(); 1")
        await wait("the download to start") { manager.runningCount == 1 }
        manager.cancel(manager.items[0])
        XCTAssertEqual(manager.items[0].state, .cancelled)
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testAReplacedFileStaysUntilTheNewOneIsComplete() async throws {
        let server = try await TestServer(pages: [
            "/page": .init(body: "<title>Page</title>"),
            "/cut.bin": .init(body: "half", headers: ["Content-Type": "application/octet-stream"], isCutShort: true),
            "/new.bin": .init(body: "new", headers: ["Content-Type": "application/octet-stream"]),
        ])
        let manager = DownloadManager(folder: folder)
        let tab = makeTab(manager)
        tab.load(server.url("/page"))
        await wait("the page") { tab.title == "Page" && !tab.isLoading }
        let file = try XCTUnwrap(folder).appendingPathComponent("mine.bin")
        try Data("precious".utf8).write(to: file)

        tab.download(server.url("/cut.bin")) { _ in file }
        await wait("the download to fail") { manager.items.count == 1 && manager.runningCount == 0 }
        guard case .failed = manager.items[0].state else { return XCTFail("\(manager.items[0].state)") }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "precious")

        tab.download(server.url("/new.bin")) { _ in file }
        await wait("the download") { manager.items.count == 2 && manager.runningCount == 0 }
        XCTAssertEqual(manager.items[0].state, .finished)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "new")
        XCTAssertNotNil(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["mine.bin"])
    }

    func testDownloadSurvivesClosingItsTab() async throws {
        let server = try await TestServer(pages: [
            "/slow.bin": .init(body: "late", headers: ["Content-Type": "application/octet-stream"], delay: 0.1),
        ])
        let manager = DownloadManager(folder: folder)
        do {
            let tab = makeTab(manager)
            tab.load(server.url("/slow.bin"))
            await wait("the download") { !manager.items.isEmpty }
            tab.close()
        }
        await wait("the file") { manager.items.first?.state == .finished }
    }
}
