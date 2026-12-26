import WebKit

/// The few things Capri needs that WebKit offers no public API for: whether a page is playing
/// sound, muting it, opening Web Inspector from a menu, and how many requests were blocked.
///
/// All of Capri's use of non-public WebKit methods is in this file. Each one is looked up when it
/// is needed, so if a future system no longer has it, the feature goes away and nothing breaks.
extension WKWebView {

    private static let playingAudioKey = "_isPlayingAudio"
    private static let setMuted = NSSelectorFromString("_setPageMuted:")

    /// Whether this version of WebKit can report and mute sound.
    var supportsMuting: Bool {
        responds(to: NSSelectorFromString(Self.playingAudioKey)) && responds(to: Self.setMuted)
    }

    /// Calls `onChange` now and whenever the page starts or stops playing sound.
    func observeAudio(_ onChange: @escaping @MainActor @Sendable (Bool) -> Void) -> AnyObject? {
        guard supportsMuting else { return nil }
        return AudioObserver(webView: self, key: Self.playingAudioKey, onChange: onChange)
    }

    /// Silences the page, or lets it be heard again. The page isn't told.
    func setSoundMuted(_ muted: Bool) {
        guard supportsMuting, let method = method(for: Self.setMuted) else { return }
        typealias SetMuted = @convention(c) (AnyObject, Selector, UInt) -> Void
        unsafeBitCast(method, to: SetMuted.self)(self, Self.setMuted, muted ? 1 : 0)
    }

    #if os(macOS)
    /// Lets Web Inspector be opened for the page, both from Capri's menu and with Inspect Element.
    /// `isInspectable` alone only lets Safari's Develop menu reach it.
    func allowInspection(_ allowed: Bool) {
        isInspectable = allowed
        let preferences = configuration.preferences
        let setter = NSSelectorFromString("_setDeveloperExtrasEnabled:")
        guard preferences.responds(to: setter), let method = preferences.method(for: setter) else { return }
        typealias SetEnabled = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
        unsafeBitCast(method, to: SetEnabled.self)(preferences, setter, ObjCBool(allowed))
    }

    private var inspector: NSObject? {
        guard responds(to: NSSelectorFromString("_inspector")) else { return nil }
        return value(forKey: "_inspector") as? NSObject
    }

    var canToggleInspector: Bool {
        guard let inspector else { return false }
        return ["show", "close", "isVisible"].allSatisfy { inspector.responds(to: NSSelectorFromString($0)) }
    }

    /// Opens Web Inspector for the page, or closes it. The web view must be inspectable.
    func toggleInspector() {
        guard canToggleInspector, let inspector else { return }
        let isOpen = inspector.value(forKey: "isVisible") as? Bool ?? false
        inspector.perform(NSSelectorFromString(isOpen ? "close" : "show"))
    }
    #else
    func allowInspection(_ allowed: Bool) { isInspectable = allowed }
    #endif
}

extension BrowserTab {
    /// WebKit calls this on the navigation delegate whenever a content rule list does something.
    /// If it stops, pages simply show no count.
    @objc(_webView:contentRuleListWithIdentifier:performedAction:forURL:)
    func webView(_ webView: WKWebView, contentRuleList identifier: String, performed action: NSObject, for url: URL) {
        guard action.responds(to: NSSelectorFromString("blockedLoad")),
              action.value(forKey: "blockedLoad") as? Bool == true,
              let kind = ContentBlockers.kind(ofList: identifier) else { return }
        blocked.add(url, kind: kind)
    }
}

private final class AudioObserver: NSObject {
    private weak var webView: WKWebView?
    private let key: String
    private let onChange: @MainActor @Sendable (Bool) -> Void

    init(webView: WKWebView, key: String, onChange: @escaping @MainActor @Sendable (Bool) -> Void) {
        self.webView = webView
        self.key = key
        self.onChange = onChange
        super.init()
        webView.addObserver(self, forKeyPath: key, options: [.initial, .new], context: nil)
    }

    /// Must be called before the web view goes away.
    func stop() {
        webView?.removeObserver(self, forKeyPath: key)
        webView = nil
    }

    deinit { stop() }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                               change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        let isPlaying = change?[.newKey] as? Bool ?? false, onChange = onChange
        MainActor.assumeIsolated { onChange(isPlaying) }
    }
}
