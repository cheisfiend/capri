import Foundation

enum AppearanceSetting: String, Codable, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "Match System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

enum SearchEngine: String, Codable, CaseIterable, Identifiable, Sendable {
    case duckDuckGo, google, bing, ecosia, startpage, brave

    var id: String { rawValue }

    var title: String {
        switch self {
        case .duckDuckGo: "DuckDuckGo"
        case .google: "Google"
        case .bing: "Bing"
        case .ecosia: "Ecosia"
        case .startpage: "Startpage"
        case .brave: "Brave Search"
        }
    }

    /// The search address, with `%@` where the query goes.
    var template: String {
        switch self {
        case .duckDuckGo: "https://duckduckgo.com/?q=%@"
        case .google: "https://www.google.com/search?q=%@"
        case .bing: "https://www.bing.com/search?q=%@"
        case .ecosia: "https://www.ecosia.org/search?q=%@"
        case .startpage: "https://www.startpage.com/do/search?q=%@"
        case .brave: "https://search.brave.com/search?q=%@"
        }
    }
}

enum NewPageSetting: String, Codable, CaseIterable, Identifiable, Sendable {
    case startPage, homepage
    var id: String { rawValue }
    var title: String {
        switch self {
        case .startPage: "Start Page"
        case .homepage: "Homepage"
        }
    }
}

/// Things a website can ask to use.
enum PermissionKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case camera, microphone, location, notifications

    var id: String { rawValue }

    var title: String {
        switch self {
        case .camera: "Camera"
        case .microphone: "Microphone"
        case .location: "Location"
        case .notifications: "Notifications"
        }
    }

    var symbolName: String {
        switch self {
        case .camera: "video"
        case .microphone: "mic"
        case .location: "location"
        case .notifications: "bell"
        }
    }

    /// How a prompt describes the request: "use your camera".
    var requestPhrase: String {
        switch self {
        case .camera: "use your camera"
        case .microphone: "use your microphone"
        case .location: "know your location"
        case .notifications: "send you notifications"
        }
    }
}

enum PermissionDecision: String, Codable, CaseIterable, Identifiable, Sendable {
    case ask, allow, deny
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ask: "Ask"
        case .allow: "Allow"
        case .deny: "Deny"
        }
    }
}

/// Every setting the user can change. Missing keys in a saved file fall back to defaults,
/// so new settings can be added without losing the old ones.
struct BrowserSettings: Codable, Equatable, Sendable {
    // General
    var appearance: AppearanceSetting = .system
    var searchEngine: SearchEngine = .duckDuckGo
    var newPage: NewPageSetting = .startPage
    var homepage: String = ""
    /// Whether launching Capri brings back the windows and tabs from last time.
    var restoreSession = true

    // Privacy
    var blockTrackers = true
    var blockAds = true
    /// Whether the block lists are refreshed from easylist.to every few days.
    var updateBlockLists = true
    var globalPrivacyControl = true
    var clearHistoryOnQuit = false
    /// Sites where tracker and ad blocking is off, without `www.`.
    var blockerExceptions: Set<String> = []

    // Security
    var httpsOnly = true
    var fraudulentWebsiteWarnings = true
    var enhancedSecurity = false
    var blockPopups = true

    // Websites
    var defaultPermissions: [PermissionKind: PermissionDecision] = [:]
    /// Decisions per site, by `SiteOrigin.key`, which override the defaults.
    var sitePermissions: [String: [PermissionKind: PermissionDecision]] = [:]
    /// When off, no site can show notifications or ask to.
    var allowNotifications = true

    /// Page zoom per site, for sites not at 100%.
    var siteZoom: [String: Double] = [:]

    var readerStyle = ReaderStyle()

    /// Whether bookmarks, history, workspaces and settings sync through iCloud.
    var syncEnabled = false

    // Advanced
    var javaScriptEnabled = true
    var webInspectorEnabled = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = BrowserSettings()
        appearance = (try? c.decodeIfPresent(AppearanceSetting.self, forKey: .appearance)) ?? d.appearance
        searchEngine = (try? c.decodeIfPresent(SearchEngine.self, forKey: .searchEngine)) ?? d.searchEngine
        newPage = (try? c.decodeIfPresent(NewPageSetting.self, forKey: .newPage)) ?? d.newPage
        homepage = (try? c.decodeIfPresent(String.self, forKey: .homepage)) ?? d.homepage
        restoreSession = (try? c.decodeIfPresent(Bool.self, forKey: .restoreSession)) ?? d.restoreSession
        blockTrackers = (try? c.decodeIfPresent(Bool.self, forKey: .blockTrackers)) ?? d.blockTrackers
        blockAds = (try? c.decodeIfPresent(Bool.self, forKey: .blockAds)) ?? d.blockAds
        updateBlockLists = (try? c.decodeIfPresent(Bool.self, forKey: .updateBlockLists)) ?? d.updateBlockLists
        globalPrivacyControl = (try? c.decodeIfPresent(Bool.self, forKey: .globalPrivacyControl)) ?? d.globalPrivacyControl
        clearHistoryOnQuit = (try? c.decodeIfPresent(Bool.self, forKey: .clearHistoryOnQuit)) ?? d.clearHistoryOnQuit
        blockerExceptions = (try? c.decodeIfPresent(Set<String>.self, forKey: .blockerExceptions)) ?? d.blockerExceptions
        httpsOnly = (try? c.decodeIfPresent(Bool.self, forKey: .httpsOnly)) ?? d.httpsOnly
        fraudulentWebsiteWarnings = (try? c.decodeIfPresent(Bool.self, forKey: .fraudulentWebsiteWarnings)) ?? d.fraudulentWebsiteWarnings
        enhancedSecurity = (try? c.decodeIfPresent(Bool.self, forKey: .enhancedSecurity)) ?? d.enhancedSecurity
        blockPopups = (try? c.decodeIfPresent(Bool.self, forKey: .blockPopups)) ?? d.blockPopups
        defaultPermissions = (try? c.decodeIfPresent([PermissionKind: PermissionDecision].self, forKey: .defaultPermissions)) ?? d.defaultPermissions
        sitePermissions = (try? c.decodeIfPresent([String: [PermissionKind: PermissionDecision]].self, forKey: .sitePermissions)) ?? d.sitePermissions
        allowNotifications = (try? c.decodeIfPresent(Bool.self, forKey: .allowNotifications)) ?? d.allowNotifications
        siteZoom = (try? c.decodeIfPresent([String: Double].self, forKey: .siteZoom)) ?? d.siteZoom
        readerStyle = (try? c.decodeIfPresent(ReaderStyle.self, forKey: .readerStyle)) ?? d.readerStyle
        syncEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .syncEnabled)) ?? d.syncEnabled
        javaScriptEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .javaScriptEnabled)) ?? d.javaScriptEnabled
        webInspectorEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .webInspectorEnabled)) ?? d.webInspectorEnabled
    }

    // MARK: Permissions

    func defaultDecision(for kind: PermissionKind) -> PermissionDecision {
        defaultPermissions[kind] ?? .ask
    }

    /// What to do when a site asks: its own setting, else the default.
    func decision(for kind: PermissionKind, origin: SiteOrigin) -> PermissionDecision {
        if kind == .notifications && !allowNotifications { return .deny }
        return sitePermissions[origin.key]?[kind] ?? defaultDecision(for: kind)
    }

    /// The same for a private window, which never uses what was saved for a site: it asks every
    /// time, unless the user turned that kind of request off everywhere.
    func privateDecision(for kind: PermissionKind) -> PermissionDecision {
        if kind == .notifications && !allowNotifications { return .deny }
        return defaultDecision(for: kind) == .deny ? .deny : .ask
    }

    mutating func setDecision(_ decision: PermissionDecision?, for kind: PermissionKind, origin: SiteOrigin) {
        var site = sitePermissions[origin.key] ?? [:]
        site[kind] = decision
        sitePermissions[origin.key] = site.isEmpty ? nil : site
    }

    /// The sites with an answer of their own for a permission, by name.
    func sites(with kind: PermissionKind) -> [(origin: SiteOrigin, decision: PermissionDecision)] {
        sitePermissions.compactMap { key, kinds in
            guard let decision = kinds[kind], let origin = SiteOrigin(key: key) else { return nil }
            return (origin, decision)
        }
        .sorted { $0.origin.key < $1.origin.key }
    }

    func blocksContent(on host: String) -> Bool {
        (blockTrackers || blockAds) && exceptions(covering: host).isEmpty
    }

    mutating func setBlocksContent(_ blocks: Bool, on host: String) {
        if blocks {
            blockerExceptions.subtract(exceptions(covering: host))
        } else {
            blockerExceptions.insert(Self.siteKey(host))
        }
    }

    /// The site itself, and any it is a subdomain of.
    private func exceptions(covering host: String) -> Set<String> {
        let key = Self.siteKey(host)
        return blockerExceptions.filter { key == $0 || key.hasSuffix(".\($0)") }
    }

    func zoom(on host: String) -> Double {
        // A damaged value could make every page of a site unreadable.
        min(max(siteZoom[Self.siteKey(host)] ?? 1, PageZoom.levels.first!), PageZoom.levels.last!)
    }

    mutating func setZoom(_ zoom: Double, on host: String) {
        siteZoom[Self.siteKey(host)] = zoom == 1 ? nil : zoom
    }

    /// Zoom levels, icons and blocking are kept by host without `www.`. Permissions are not: they
    /// belong to a `SiteOrigin`.
    static func siteKey(_ host: String) -> String {
        let lower = host.lowercased()
        return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
    }

    /// Where new windows and tabs start, or nil for the start page.
    var newPageURL: URL? {
        guard newPage == .homepage else { return nil }
        return url(for: homepage)
    }

    /// The page for whatever the user typed: an address, or a search with their search engine.
    func url(for input: String) -> URL? { AddressResolver.url(for: input, searchTemplate: searchEngine.template) }

    func searchURL(for query: String) -> URL? { AddressResolver.searchURL(for: query, template: searchEngine.template) }
}

/// The saved settings, shared by every window.
@MainActor
final class SettingsStore: ObservableObject {

    static let shared = SettingsStore()

    @Published var values: BrowserSettings {
        didSet {
            guard values != oldValue else { return }
            file.save(values, after: .milliseconds(200))
        }
    }

    private let file: JSONFileStore<BrowserSettings>
    /// Whether the saved file was there and could be read.
    var wasLoaded: Bool { file.wasLoaded }

    init(folder: URL? = nil) {
        file = JSONFileStore(name: "Settings", folder: folder)
        values = file.load() ?? BrowserSettings()
    }

    /// Writes a change that is still waiting to be saved.
    func flush() { file.flush() }
}

// Saved as JSON objects keyed by name rather than arrays of pairs.
extension PermissionKind: CodingKeyRepresentable {}
