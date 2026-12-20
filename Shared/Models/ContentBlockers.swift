import Foundation
import WebKit

/// Capri's tracker and ad blocking, built on WebKit content rule lists: the rules run inside
/// WebKit, so blocked requests never leave the Mac and pages can't see or undo the blocking.
///
/// The domain lists below are Capri's own, written by hand from well-known tracking and ad
/// networks. Third-party filter lists such as EasyList and EasyPrivacy are not included,
/// because their licenses (GPL / CC BY-SA) would put conditions on Capri's code.
@MainActor
final class ContentBlockers {

    static let shared = ContentBlockers()

    /// Bump when the lists change, so compiled copies are rebuilt.
    private static let version = 1
    private static let prefix = "capri."

    private let store = WKContentRuleListStore.default()
    private var compiled: [String: WKContentRuleList] = [:]
    private var tidied = false

    /// The rule lists the settings call for, compiling any that aren't ready yet.
    func ruleLists(for settings: BrowserSettings) async -> [WKContentRuleList] {
        var lists: [WKContentRuleList] = []
        let exceptions = settings.blockerExceptions.sorted()
        if settings.blockTrackers, let list = await list(named: "trackers", rules: Self.trackerRules, exceptions: exceptions) {
            lists.append(list)
        }
        if settings.blockAds, let list = await list(named: "ads", rules: Self.adRules, exceptions: exceptions) {
            lists.append(list)
        }
        return lists
    }

    private func list(named name: String, rules: [[String: Any]], exceptions: [String]) async -> WKContentRuleList? {
        // Exceptions are part of each list, since "ignore-previous-rules" only reaches rules
        // in its own list. The identifier changes with them.
        let key = "\(Self.prefix)\(name).v\(Self.version).\(Self.stableHash(exceptions.joined(separator: ",")))"
        if let list = compiled[key] { return list }

        if let existing = try? await store?.contentRuleList(forIdentifier: key) {
            compiled[key] = existing
            return existing
        }

        var all = rules
        if !exceptions.isEmpty {
            all.append([
                "trigger": ["url-filter": ".*", "if-domain": exceptions.flatMap { [$0, "*\($0)"] }],
                "action": ["type": "ignore-previous-rules"],
            ])
        }
        guard let data = try? JSONSerialization.data(withJSONObject: all),
              let json = String(data: data, encoding: .utf8) else { return nil }
        do {
            let list = try await store?.compileContentRuleList(forIdentifier: key, encodedContentRuleList: json)
            compiled[key] = list
            await removeStaleLists(keeping: key, name: name)
            return list
        } catch {
            assertionFailure("Content rule list \(name) failed to compile: \(error)")
            return nil
        }
    }

    /// Removes compiled copies left by older versions or older exception lists.
    private func removeStaleLists(keeping key: String, name: String) async {
        guard let store, let identifiers = await store.availableIdentifiers() else { return }
        for identifier in identifiers where identifier.hasPrefix("\(Self.prefix)\(name).") && identifier != key {
            try? await store.removeContentRuleList(forIdentifier: identifier)
            compiled[identifier] = nil
        }
    }

    /// FNV-1a, so identifiers stay the same from launch to launch (`hashValue` doesn't).
    private static func stableHash(_ string: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 36)
    }

    // MARK: - Rules

    /// A rule blocking a domain and its subdomains when loaded by another site.
    private static func block(_ domain: String) -> [String: Any] {
        let escaped = domain.replacingOccurrences(of: ".", with: "\\.")
        return [
            "trigger": [
                "url-filter": "^[^:]+://+([^:/]+\\.)?\(escaped)[:/]",
                "load-type": ["third-party"],
            ],
            "action": ["type": "block"],
        ]
    }

    static let trackerDomains = [
        // Analytics and tag managers
        "google-analytics.com", "googletagmanager.com", "analytics.google.com",
        "scorecardresearch.com", "quantserve.com", "quantcount.com", "chartbeat.com", "chartbeat.net",
        "hotjar.com", "hotjar.io", "mouseflow.com", "crazyegg.com", "fullstory.com", "clarity.ms",
        "mixpanel.com", "heapanalytics.com", "amplitude.com", "segment.io", "cdn.segment.com",
        "kissmetrics.io", "statcounter.com", "mc.yandex.ru", "nr-data.net", "js-agent.newrelic.com",
        // Social network pixels
        "connect.facebook.net", "pixel.facebook.com", "analytics.tiktok.com", "ads-twitter.com",
        "analytics.twitter.com", "px.ads.linkedin.com", "snap.licdn.com", "ct.pinterest.com",
        "tr.snapchat.com", "sc-static.net", "bat.bing.com",
        // Data brokers and cross-site identity
        "demdex.net", "omtrdc.net", "everesttech.net", "krxd.net", "bluekai.com", "exelator.com",
        "crwdcntrl.net", "tapad.com", "agkn.com", "rlcdn.com", "mathtag.com", "addthis.com",
        "sharethis.com", "liadm.com", "id5-sync.com", "adsymptotic.com",
    ]

    static let adDomains = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "adservice.google.com",
        "amazon-adsystem.com", "adnxs.com", "rubiconproject.com", "pubmatic.com", "openx.net",
        "casalemedia.com", "indexww.com", "criteo.com", "criteo.net", "taboola.com", "outbrain.com",
        "adsrvr.org", "advertising.com", "moatads.com", "adform.net", "smartadserver.com", "media.net",
        "bidswitch.net", "33across.com", "sharethrough.com", "teads.tv", "yieldmo.com",
        "contextweb.com", "lijit.com", "sovrn.com", "3lift.com", "gumgum.com", "revcontent.com",
        "mgid.com", "zedo.com", "popads.net", "propellerads.com", "serving-sys.com",
        "flashtalking.com", "adroll.com", "quantcast.com", "zemanta.com",
    ]

    static var trackerRules: [[String: Any]] { trackerDomains.map(block) }

    static var adRules: [[String: Any]] {
        adDomains.map(block) + [[
            // Hide the empty boxes that blocked ads leave behind.
            "trigger": ["url-filter": ".*"],
            "action": [
                "type": "css-display-none",
                "selector": "ins.adsbygoogle, [id^='google_ads_iframe'], [id^='div-gpt-ad']",
            ],
        ]]
    }
}

private extension WKContentRuleListStore {
    func availableIdentifiers() async -> [String]? {
        await withCheckedContinuation { continuation in
            getAvailableContentRuleListIdentifiers { continuation.resume(returning: $0) }
        }
    }
}
