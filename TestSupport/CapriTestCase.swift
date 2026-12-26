import Foundation
import WebKit
import XCTest
#if HOSTED_TESTS
@testable import Capri
#endif

/// Points Capri's stores at a temporary folder, so tests never touch real browsing data.
@MainActor
class CapriTestCase: XCTestCase {
    private static let sandbox: URL = {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("CapriTests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// Blocking without any lists, so tests don't compile the full ones or go online.
    private static let blockers = ContentBlockers(
        files: FilterListFiles(builtIn: sandbox, folder: sandbox, fetch: { _ in throw FilterListError.download }),
        store: WKContentRuleListStore(url: sandbox)
    )

    /// A fresh folder for one test.
    private(set) var folder: URL!

    override func setUp() async throws {
        StorageLocation.folder = Self.sandbox
        BrowsingData.websiteData = .nonPersistent()
        ContentBlockers.shared = Self.blockers
        folder = Self.sandbox.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        SettingsStore.shared.values = BrowserSettings()
        WorkspaceStore.shared = WorkspaceStore(folder: folder)
        HistoryStore.shared.clear(since: nil)
        ClosedTabList.shared.removeAll()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Pretends the user just clicked in the page, which nothing but a real event can do otherwise.
    func pretendClick(in tab: BrowserTab) async throws {
        _ = try await tab.webView.callAsyncJavaScript("\(ClickedElement.gestureTime) = performance.now()", in: nil,
                                                      contentWorld: ClickedElement.world)
    }

    /// Waits for a condition, checking often, and fails when it doesn't come true in time.
    func wait(_ what: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line,
              until condition: () -> Bool) async {
        let deadline = Date.now.addingTimeInterval(timeout)
        while !condition() {
            if Date.now > deadline {
                XCTFail("Timed out waiting for \(what)", file: file, line: line)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
