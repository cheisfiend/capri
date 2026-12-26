import Foundation
import WebKit

/// Keeps the app away from the user's own data while it runs only to be tested.
@MainActor
enum TestHost {

    /// Must come before anything is read. Does nothing unless Xcode started the app to test it.
    static func prepare() {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil else { return }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("CapriTestHost-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        StorageLocation.folder = folder
        BrowsingData.websiteData = .nonPersistent()
        // No lists, so nothing is compiled or fetched.
        ContentBlockers.shared = ContentBlockers(
            files: FilterListFiles(builtIn: folder, folder: folder, fetch: { _ in throw FilterListError.download }),
            store: WKContentRuleListStore(url: folder)
        )
        #endif
    }
}
