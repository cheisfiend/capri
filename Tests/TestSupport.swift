import Foundation
import Network
import WebKit
import XCTest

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

/// A tiny web server on this Mac, so page loads in tests don't need the internet.
final class TestServer: @unchecked Sendable {
    struct Page {
        var body: String
        var headers: [String: String] = ["Content-Type": "text/html"]
        var status = "200 OK"
        /// Seconds before the answer is sent, for pages with slow parts.
        var delay: TimeInterval = 0
        /// The name and password it takes, as `name:password`. Without them it answers 401.
        var signIn: String?
        /// Breaks the connection after the body, as if the network went away, by promising more.
        var isCutShort = false
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "TestServer")
    private var pages: [String: Page]
    private var hits: [String] = []

    var requestedPaths: [String] { queue.sync { hits } }

    init(pages: [String: Page]) async throws {
        self.pages = pages
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.receive(connection, Data())
        }
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { [listener] state in
                if case .ready = state {
                    listener.stateUpdateHandler = nil
                    ready.resume()
                }
            }
            listener.start(queue: queue)
        }
    }

    deinit { listener.cancel() }

    /// With another `host`, such as 127.0.0.1, the same page belongs to another site.
    func url(_ path: String, host: String = "localhost") -> URL {
        URL(string: "http://\(host):\(listener.port!.rawValue)\(path)")!
    }

    private func receive(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, _ in
            guard let self else { return }
            let buffer = buffer + (data ?? Data())
            guard let text = String(data: buffer, encoding: .utf8), text.contains("\r\n\r\n") else {
                if done { connection.cancel() } else { self.receive(connection, buffer) }
                return
            }
            let path = text.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            self.hits.append(path)
            var page = self.pages[path] ?? Page(body: "missing", status: "404 Not Found")
            if let signIn = page.signIn, !text.contains("Basic \(Data(signIn.utf8).base64EncodedString())") {
                page = Page(body: "<title>Denied</title>", headers: ["Content-Type": "text/html", "WWW-Authenticate": "Basic realm=\"Attic\""],
                            status: "401 Unauthorized")
            }
            let body = Data(page.body.utf8)
            let length = body.count + (page.isCutShort ? 1_000 : 0)
            var head = "HTTP/1.1 \(page.status)\r\nContent-Length: \(length)\r\nConnection: close\r\n"
            for (name, value) in page.headers { head += "\(name): \(value)\r\n" }
            let response = Data((head + "\r\n").utf8) + body
            self.queue.asyncAfter(deadline: .now() + page.delay) {
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
}
