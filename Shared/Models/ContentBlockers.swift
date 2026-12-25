import Combine
import Foundation
import os
import WebKit

/// Capri's tracker and ad blocking, built on WebKit content rule lists: the rules run inside
/// WebKit, so blocked requests never leave the Mac and pages can't see or undo the blocking.
///
/// The rules come from EasyList and EasyPrivacy, which are part of the app, and can be refreshed
/// from easylist.to. Compiling them takes a few seconds, once for each version of the lists;
/// until it is done a short list of Capri's own stands in, so the first page never waits.
@MainActor
final class ContentBlockers: ObservableObject {

    static var shared = ContentBlockers()

    /// What a rule list blocks.
    enum Kind: String, CaseIterable, Sendable {
        case trackers, ads

        var source: FilterListSource { self == .trackers ? .easyPrivacy : .easyList }
    }

    /// Changes when better rule lists become available, so open windows can switch to them.
    @Published private(set) var revision = 0

    /// Bump when the converter changes, so compiled copies are rebuilt.
    private static let version = 2
    /// WebKit takes up to 150,000 rules a list. Smaller ones need less memory to compile, and
    /// more filters can come without reaching the limit.
    nonisolated static let rulesPerList = 50_000
    nonisolated private static let prefix = "capri."

    private let files: FilterListFiles
    private let store: WKContentRuleListStore?
    private var ready: [Kind: [WKContentRuleList]] = [:]
    private var starters: [Kind: WKContentRuleList] = [:]
    private var preparation: Task<Void, Never>?

    init(files: FilterListFiles, store: WKContentRuleListStore?) {
        self.files = files
        self.store = store
    }

    /// Blocking with Capri's own lists.
    convenience init() { self.init(files: FilterListFiles(), store: .default()) }

    /// The rule lists the settings call for: the full ones, or the short ones while those compile.
    func ruleLists(for settings: BrowserSettings) async -> [WKContentRuleList] {
        let kinds = Kind.allCases.filter { $0 == .trackers ? settings.blockTrackers : settings.blockAds }
        guard !kinds.isEmpty else { return [] }
        if ready.isEmpty { await loadCompiled() }
        if ready.isEmpty { prepare() }

        var lists: [WKContentRuleList] = []
        for kind in kinds {
            if let full = ready[kind] {
                lists += full
            } else if let starter = await starter(for: kind) {
                lists.append(starter)
            }
        }
        return lists
    }

    /// Waits until the full lists are ready, or have failed.
    func prepared() async {
        if ready.isEmpty { await loadCompiled() }
        if ready.isEmpty { prepare() }
        await preparation?.value
    }

    /// Which kind of list a blocked request was stopped by.
    nonisolated static func kind(ofList identifier: String) -> Kind? {
        guard identifier.hasPrefix(prefix) else { return nil }
        return Kind(rawValue: String(identifier.dropFirst(prefix.count).prefix { $0 != "." }))
    }

    // MARK: - Full lists

    /// Uses the copies WebKit compiled earlier, if they are still there for the current lists.
    private func loadCompiled() async {
        guard let store, let identifiers = await store.availableIdentifiers() else { return }
        let suffix = files.key.suffix
        var found: [Kind: [WKContentRuleList]] = [:]
        for kind in Kind.allCases {
            // Named like `capri.ads.v2.abc.1of3`, so a missing part shows.
            let names = identifiers.filter { $0.hasPrefix("\(Self.prefix)\(kind.rawValue).v\(Self.version).\(suffix).") }
            guard let first = names.first, let count = Int(first.components(separatedBy: "of").last ?? ""),
                  names.count == count else { return }
            for name in names.sorted() {
                guard let list = try? await store.contentRuleList(forIdentifier: name) else { return }
                found[kind, default: []].append(list)
            }
        }
        if ready.isEmpty { ready = found }
    }

    /// Compiles the lists in the background, falling back to the ones in the app when a
    /// downloaded copy doesn't work.
    private func prepare() {
        guard preparation == nil else { return }
        preparation = Task {
            defer { preparation = nil }
            do {
                try await use(files.load(), key: files.key)
            } catch {
                blockerLog.error("Can't compile the block lists: \(error.localizedDescription, privacy: .public)")
                guard files.hasDownloads else { return }
                files.removeDownloads()
                do {
                    try await use(files.load(), key: files.key)
                } catch {
                    blockerLog.error("Can't compile the built-in block lists: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    /// Converts and compiles lists, then switches to them. Nothing changes if it fails.
    private func use(_ texts: [FilterListSource: String], key: FilterListFiles.Key) async throws {
        guard let store else { throw FilterListError.unreadable }
        let converted = try await Task.detached(priority: .userInitiated) { try Self.convert(texts) }.value
        var compiled: [Kind: [WKContentRuleList]] = [:]
        var names: Set<String> = []
        for (kind, lists) in converted {
            for (index, json) in lists.enumerated() {
                let name = "\(Self.prefix)\(kind.rawValue).v\(Self.version).\(key.suffix).\(index + 1)of\(lists.count)"
                guard let list = try await store.compileContentRuleList(forIdentifier: name, encodedContentRuleList: json) else {
                    throw FilterListError.unreadable
                }
                compiled[kind, default: []].append(list)
                names.insert(name)
            }
        }
        ready = compiled
        revision += 1
        await removeStaleLists(keeping: names)
    }

    nonisolated private static func convert(_ texts: [FilterListSource: String]) throws -> [Kind: [String]] {
        var converters: [Kind: FilterListConverter] = [:]
        for kind in Kind.allCases {
            guard let text = texts[kind.source] else { throw FilterListError.unreadable }
            let converter = FilterListConverter(text)
            guard !converter.blocking.isEmpty else { throw FilterListError.unreadable }
            converters[kind] = converter
        }
        // An exception in either list is meant for both.
        let exceptions = Kind.allCases.flatMap { converters[$0]?.exceptions ?? [] }
        return converters.mapValues { converter in
            let hiding = converter.hidingRules()
            return converter.blockingLists(exceptions: exceptions, limit: rulesPerList)
                + (hiding.isEmpty ? [] : [FilterListConverter.json(hiding)])
        }
    }

    /// Removes compiled copies of older lists. Lists in use stay in memory.
    private func removeStaleLists(keeping names: Set<String>) async {
        guard let store, let identifiers = await store.availableIdentifiers() else { return }
        for identifier in identifiers
        where identifier.hasPrefix(Self.prefix) && !identifier.contains(".starter.") && !names.contains(identifier) {
            try? await store.removeContentRuleList(forIdentifier: identifier)
        }
    }

    // MARK: - Updates

    /// What the last update did, for Settings.
    enum UpdateState: Equatable { case idle, updating, failed }
    @Published private(set) var updateState = UpdateState.idle

    /// When the lists in use were published.
    var listDate: Date? { files.key.date }

    /// How often EasyList asks to be checked.
    private static let updateInterval: TimeInterval = 4 * 86_400

    /// Fetches new lists if the settings allow it and the current ones are old.
    func updateIfDue(settings: BrowserSettings, now: Date = .now) async {
        guard settings.updateBlockLists, settings.blockTrackers || settings.blockAds else { return }
        let last = [files.lastCheck, listDate].compactMap { $0 }.max() ?? .distantPast
        guard now.timeIntervalSince(last) > Self.updateInterval else { return }
        await update()
    }

    /// Fetches the newest lists. The current ones stay in use unless the new ones all arrive,
    /// look right and compile.
    func update() async {
        guard updateState != .updating else { return }
        updateState = .updating
        await prepared()
        do {
            let texts = try await files.download()
            let key = FilterListFiles.Key(texts)
            if key != files.key {
                try await use(texts, key: key)
                try files.keep(texts)
            }
            files.markChecked()
            updateState = .idle
        } catch {
            blockerLog.error("Can't update the block lists: \(error.localizedDescription, privacy: .public)")
            updateState = .failed
        }
    }

    // MARK: - Starter lists

    private func starter(for kind: Kind) async -> WKContentRuleList? {
        if let list = starters[kind] { return list }
        let domains = kind == .trackers ? Self.trackerDomains : Self.adDomains
        let converter = FilterListConverter(domains.map { "||\($0)^$third-party" }.joined(separator: "\n"))
        guard let json = converter.blockingLists(exceptions: [], limit: Self.rulesPerList).first else { return nil }
        let list = try? await store?.compileContentRuleList(
            forIdentifier: "\(Self.prefix)\(kind.rawValue).starter.v\(Self.version)", encodedContentRuleList: json
        )
        starters[kind] = list
        return list
    }

    /// Well-known trackers and ad networks, written by hand for Capri. Only used until the full
    /// lists are compiled for the first time.
    static let trackerDomains = [
        "google-analytics.com", "googletagmanager.com", "scorecardresearch.com", "quantserve.com",
        "chartbeat.com", "hotjar.com", "mouseflow.com", "fullstory.com", "clarity.ms", "mixpanel.com",
        "amplitude.com", "segment.io", "mc.yandex.ru", "nr-data.net", "connect.facebook.net",
        "analytics.tiktok.com", "ads-twitter.com", "px.ads.linkedin.com", "snap.licdn.com",
        "ct.pinterest.com", "bat.bing.com", "demdex.net", "omtrdc.net", "everesttech.net", "krxd.net",
        "bluekai.com", "crwdcntrl.net", "tapad.com", "agkn.com", "rlcdn.com", "mathtag.com", "id5-sync.com",
    ]
    static let adDomains = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "amazon-adsystem.com",
        "adnxs.com", "rubiconproject.com", "pubmatic.com", "openx.net", "casalemedia.com", "criteo.com",
        "criteo.net", "taboola.com", "outbrain.com", "adsrvr.org", "moatads.com", "adform.net",
        "smartadserver.com", "media.net", "bidswitch.net", "33across.com", "sharethrough.com", "teads.tv",
        "lijit.com", "3lift.com", "gumgum.com", "mgid.com", "popads.net", "propellerads.com",
    ]
}

private let blockerLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Capri", category: "blocking")

private extension WKContentRuleListStore {
    func availableIdentifiers() async -> [String]? {
        await withCheckedContinuation { continuation in
            getAvailableContentRuleListIdentifiers { continuation.resume(returning: $0) }
        }
    }
}
