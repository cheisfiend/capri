import Foundation
import WebKit

/// One file being downloaded, or downloaded since Capri opened.
@MainActor
final class DownloadItem: ObservableObject, Identifiable {
    enum State: Equatable {
        case running, finished, cancelled
        case failed(String)
    }

    let id = UUID()
    @Published fileprivate(set) var fileName: String
    @Published fileprivate(set) var state: State = .running
    /// From 0 to 1, or nil while the size isn't known.
    @Published fileprivate(set) var progress: Double?
    /// Where the file is, or will be.
    fileprivate(set) var fileURL: URL?
    /// Where it is until it is complete, when it will replace a file that is still there.
    fileprivate var temporaryURL: URL?
    /// What to delete when the download doesn't finish.
    fileprivate var partialURL: URL? { temporaryURL?.deletingLastPathComponent() ?? fileURL }

    /// Asks the user where to save the file, given its name. Without it, the file goes to Downloads.
    fileprivate var chooseDestination: ((String) async -> URL?)?

    fileprivate var download: WKDownload?
    fileprivate var observation: NSKeyValueObservation?

    fileprivate init(fileName: String, download: WKDownload?) {
        self.fileName = fileName
        self.download = download
    }

    var isRunning: Bool { state == .running }
}

/// Saves files from the web to the Downloads folder and keeps the list the side panel shows.
///
/// The list lives in memory only. Normal windows share one manager; a private window has its
/// own, which goes away with it.
@MainActor
final class DownloadManager: NSObject, ObservableObject {

    static let shared = DownloadManager()

    /// Newest first.
    @Published private(set) var items: [DownloadItem] = []

    private let folder: URL?

    /// The Downloads folder on a Mac. On iOS, Capri's own folder in the Files app.
    nonisolated static var defaultFolder: URL? {
        #if os(macOS)
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        #else
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        #endif
    }

    init(folder: URL? = DownloadManager.defaultFolder) {
        self.folder = folder
    }

    var runningCount: Int { items.filter(\.isRunning).count }

    /// Follows a download. With `chooseDestination`, the user is asked where to save the file.
    func add(_ download: WKDownload, chooseDestination: ((String) async -> URL?)? = nil) {
        download.delegate = self
        let name = download.originalRequest?.url?.lastPathComponent ?? ""
        let item = DownloadItem(fileName: Self.safeName(name), download: download)
        item.observation = download.progress.observe(\.fractionCompleted, options: [.initial, .new]) { [weak item] progress, _ in
            let value = progress.totalUnitCount > 0 ? progress.fractionCompleted : nil
            Task { @MainActor in item?.progress = value }
        }
        item.chooseDestination = chooseDestination
        items.insert(item, at: 0)
    }

    func cancel(_ item: DownloadItem) {
        guard item.isRunning else { return }
        let download = item.download
        finish(item, as: .cancelled)
        download?.cancel { [partialURL = item.partialURL] _ in Self.removePartialFile(at: partialURL) }
    }

    /// Takes an item off the list, cancelling it if it is still running. The file stays.
    func remove(_ item: DownloadItem) {
        cancel(item)
        items.removeAll { $0.id == item.id }
    }

    /// Takes everything that isn't running off the list.
    func clearFinished() {
        items.removeAll { !$0.isRunning }
    }

    func cancelAll() {
        items.forEach(cancel)
        items.removeAll()
    }

    // MARK: - Private

    private func item(for download: WKDownload) -> DownloadItem? {
        items.first { $0.download === download }
    }

    private func finish(_ item: DownloadItem, as state: DownloadItem.State) {
        item.state = state
        item.observation = nil
        item.download = nil
        // The row redraws itself, but the panel and the quit check look at the whole list.
        objectWillChange.send()
    }

    private static func removePartialFile(at url: URL?) {
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    private static let noAccessMessage =
        "Capri can't use your Downloads folder. Allow it in System Settings › Privacy & Security › Files & Folders."

    /// Waits for the user's answer when macOS asks, so never call it on the main thread.
    nonisolated private static func canUse(_ folder: URL) -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil
    }

    /// A name that stays inside the folder and doesn't hide the file.
    static func safeName(_ suggested: String) -> String {
        let name = suggested
            .components(separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
            .drop { $0 == "." }
        return name.isEmpty ? "Download" : String(name)
    }

    /// Adds a number when the name is taken, as Finder does: "file 2.pdf".
    static func freeURL(for name: String, in folder: URL, isTaken: (URL) -> Bool) -> URL {
        let first = folder.appendingPathComponent(name)
        guard isTaken(first) else { return first }
        let base = first.deletingPathExtension().lastPathComponent
        let suffix = first.pathExtension.isEmpty ? "" : "." + first.pathExtension
        return (2...).lazy
            .map { folder.appendingPathComponent("\(base) \($0)\(suffix)") }
            .first { !isTaken($0) }!
    }
}

extension DownloadManager: WKDownloadDelegate {
    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping @MainActor (URL?) -> Void
    ) {
        guard let item = item(for: download) else { return completionHandler(nil) }
        if let choose = item.chooseDestination {
            Task {
                let url = await choose(Self.safeName(suggestedFilename))
                guard item.isRunning, let url else {
                    // Changing one's mind isn't worth a line in the list.
                    remove(item)
                    return completionHandler(nil)
                }
                item.fileURL = url
                item.fileName = url.lastPathComponent
                // The save panel has already asked about replacing the file, but it stays until the
                // new one is complete.
                if FileManager.default.fileExists(atPath: url.path) {
                    do {
                        item.temporaryURL = try FileManager.default
                            .url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
                            .appendingPathComponent(url.lastPathComponent)
                    } catch {
                        item.fileURL = nil
                        finish(item, as: .failed(error.localizedDescription))
                        return completionHandler(nil)
                    }
                }
                completionHandler(item.temporaryURL ?? url)
            }
            return
        }
        guard let folder else { return completionHandler(nil) }
        Task {
            // The first time, macOS asks the user whether Capri may use the folder. Reading it here,
            // off the main thread, keeps the rest of Capri working until they answer.
            let isAllowed = await Task.detached { Self.canUse(folder) }.value
            guard item.isRunning else { return completionHandler(nil) }
            guard isAllowed else {
                finish(item, as: .failed(Self.noAccessMessage))
                return completionHandler(nil)
            }
            // Two downloads can ask for the same name before either file exists.
            let reserved = Set(items.filter(\.isRunning).compactMap(\.fileURL))
            let url = Self.freeURL(for: Self.safeName(suggestedFilename), in: folder) {
                reserved.contains($0) || FileManager.default.fileExists(atPath: $0.path)
            }
            item.fileURL = url
            item.fileName = url.lastPathComponent
            completionHandler(url)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download) else { return }
        if let temporary = item.temporaryURL, let url = item.fileURL {
            defer { Self.removePartialFile(at: temporary.deletingLastPathComponent()) }
            do {
                // On its own when the old file is gone by now.
                if FileManager.default.fileExists(atPath: url.path) {
                    _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary, options: .usingNewMetadataOnly)
                } else {
                    try FileManager.default.moveItem(at: temporary, to: url)
                }
            } catch {
                return finish(item, as: .failed(error.localizedDescription))
            }
        }
        #if os(macOS)
        // Marks the file as coming from the internet, so macOS checks it before it is opened.
        if var url = item.fileURL {
            var values = URLResourceValues()
            values.quarantineProperties = [
                kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
                kLSQuarantineAgentNameKey as String: "Capri",
            ]
            try? url.setResourceValues(values)
        }
        #endif
        item.progress = 1
        finish(item, as: .finished)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let item = item(for: download) else { return }
        Self.removePartialFile(at: item.partialURL)
        finish(item, as: .failed(error.localizedDescription))
    }
}
