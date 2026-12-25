import Combine
import Foundation
import WebKit

/// One open tab: a `WKWebView` plus the published state the interface draws from.
///
/// Uses only WebKit and Foundation so it can be shared with a future iOS app.
@MainActor
final class BrowserTab: NSObject, ObservableObject, Identifiable {

    let id = UUID()
    let webView: WKWebView
    /// Private tabs keep no history and use a data store that is thrown away.
    let isPrivate: Bool
    /// Find in page (⌘F).
    let find: FindInPage
    /// Reader Mode (⇧⌘R).
    let reader: ReaderMode

    @Published private(set) var title: String = "" { didSet { if title != oldValue { onSessionChange?() } } }
    @Published private(set) var url: URL? { didSet { if url != oldValue { onSessionChange?() } } }
    /// The page's icon, for the tab list.
    @Published private(set) var iconData: Data?
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false
    @Published private(set) var estimatedProgress: Double = 0
    /// A page Capri draws itself (History, Bookmarks) showing in place of the web view.
    @Published private(set) var internalPage: InternalPage? { didSet { onSessionChange?() } }

    /// Sites asking for the camera, microphone, location or notifications; the first is on screen.
    @Published private(set) var permissionRequests: [PermissionRequest] = []
    /// Whether the page is using the camera or microphone right now.
    @Published private(set) var isUsingCamera = false
    @Published private(set) var isUsingMicrophone = false

    /// Whether the tab stays at the top of the side panel. Set by its `TabStore`.
    @Published var isPinned = false { didSet { if isPinned != oldValue { onSessionChange?() } } }
    /// Whether the page is playing sound, even while it is muted.
    @Published private(set) var isPlayingAudio = false
    @Published private(set) var isMuted = false
    /// The page's zoom, 1 being its normal size.
    @Published private(set) var zoom = 1.0
    /// Where a private window keeps its zoom levels, instead of in the settings.
    var privateZoom: PrivateZoom?
    /// Called when zoom changes in a private window, so its other tabs of the site follow.
    var onPrivateZoomChange: (@MainActor () -> Void)?
    /// What the open context menu is for.
    var clickedElement = ClickedElement()

    /// Dialogs the page opened; the first is on screen.
    @Published private(set) var dialogs: [PageDialog] = []
    private var hasShownDialog = false
    private var stopsDialogs = false

    /// Why the last page failed to load, shown in place of the page until the next load.
    @Published private(set) var loadError: LoadError?
    /// The address of the page actually on screen. Unlike `url`, it doesn't change until a
    /// new page has connected, so the lock never shows for a page that hasn't been verified.
    @Published private(set) var committedURL: URL?

    /// An http page HTTPS-Only is trying over https, so a failure can offer the http page.
    private var pendingUpgrade: URL?
    /// Sites the user chose to open without encryption in this tab.
    private var insecureHostsAllowed: Set<String> = []

    /// What the address field shows: a page that failed to load, or the current page.
    var displayURL: URL? { loadError?.url ?? url }

    /// Whether everything on the page came over an encrypted connection.
    @Published private(set) var hasOnlySecureContent = false

    /// The history entry for the page on screen, so a title that arrives late can be saved.
    private var currentVisit: (id: HistoryEntry.ID, url: URL)?
    /// WebKit's entry for that page, which stays the same when the page only edits its address.
    private weak var visitedItem: WKBackForwardListItem?
    /// Whether the page on screen is the one from before the load that failed.
    private var failedBeforeConnecting = false

    /// Asked to create a tab for a page that opens a new window (`target="_blank"`, `window.open`).
    /// Must return the new tab's web view, built from the given configuration.
    var onRequestNewTab: (@MainActor (WKWebViewConfiguration, WKNavigationAction) -> WKWebView?)?

    /// Asked to open a link for another app, such as an email address. `host` is the site that
    /// asked, or nil when the user typed the address.
    var onOpenExternalURL: (@MainActor (_ url: URL, _ host: String?, _ isUserAction: Bool) -> Void)?

    /// The window's tabs, which this one belongs to.
    weak var store: TabStore?

    /// Takes over responses that are files to keep rather than pages to show.
    weak var downloads: DownloadManager?
    /// Whether a page opened this tab. It closes again if it only starts a download.
    var isOpenedByPage = false

    #if os(macOS)
    /// Asked to show the file picker for a file input. Must answer once, with nil to cancel.
    var onChooseFiles: (@MainActor (WKOpenPanelParameters, @escaping @MainActor ([URL]?) -> Void) -> Void)?
    #endif

    /// Called when the address, title or Capri page changes, so the session can be saved.
    var onSessionChange: (@MainActor () -> Void)?

    /// Waited for before each page loads, so tracker and ad blocking is in place first.
    var whenReady: (@MainActor () async -> Void)?

    /// The tracker and ad lists of the window. Which ones are in use depends on the page's site.
    var ruleLists: [WKContentRuleList] = [] {
        didSet { applyRuleLists(for: committedURL, SettingsStore.shared.values) }
    }
    private var attachedLists: [WKContentRuleList] = []
    /// What was blocked on the page.
    let blocked = BlockedRequests()

    /// Called when the page closes itself with `window.close()`.
    var onRequestClose: (@MainActor () -> Void)?

    private var observations: [NSKeyValueObservation] = []
    private var audioObserver: AnyObject?
    private var readerObserver: AnyCancellable?
    private var iconURLs: [URL] = []
    private var iconTask: Task<Void, Never>?

    /// A tab with no page loaded yet shows the start page.
    var isBlank: Bool { url == nil && !isLoading && internalPage == nil && loadError == nil }

    /// Whether a web page is on screen, and not Capri's own page, an error or nothing.
    var isShowingWebPage: Bool { committedURL != nil && internalPage == nil && loadError == nil }

    /// The title to show in the tab list.
    var displayTitle: String {
        if let internalPage { return internalPage.title }
        if let loadError { return loadError.url?.host ?? loadError.title }
        if !title.isEmpty { return title }
        if let url { return AddressResolver.displayString(for: url) }
        return "New Tab"
    }

    /// Makes each tab's web view. The macOS app sets its own, which has Capri's context menu.
    static var makeWebView: (WKWebViewConfiguration) -> WKWebView = { WKWebView(frame: .zero, configuration: $0) }

    init(configuration: WKWebViewConfiguration, url: URL? = nil, isPrivate: Bool = false) {
        webView = Self.makeWebView(configuration)
        self.isPrivate = isPrivate
        find = FindInPage(webView: webView)
        reader = ReaderMode(page: webView)
        super.init()

        webView.allowsBackForwardNavigationGestures = true
        #if os(macOS)
        webView.allowsMagnification = true
        #endif
        webView.navigationDelegate = self
        webView.uiDelegate = self
        apply(SettingsStore.shared.values)

        observeWebView()
        readerObserver = reader.$webView.dropFirst().sink { [weak self] article in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.find.close()
                self.find.webView = article ?? self.webView
            }
        }
        audioObserver = webView.observeAudio { [weak self] in self?.isPlayingAudio = $0 }

        reader.onOpen = { [weak self] url, inNewTab in
            if inNewTab { self?.store?.newTab(url: url, select: false) } else { self?.load(url) }
        }

        if let url {
            load(url)
        }
    }

    // MARK: - Restoring

    /// The page a restored tab loads once it is selected.
    private var sleepingURL: URL?

    /// Shows a tab from the last session without loading it yet, so launching with many tabs is quick.
    func restore(_ saved: SavedTab) {
        internalPage = saved.page
        isPinned = saved.isPinned
        guard let url = saved.url else { return }
        sleepingURL = url
        self.url = url
        title = saved.title
        iconData = FaviconStore.shared.iconData(for: url)
    }

    /// Loads a restored tab's page, the first time it is selected.
    func wake() {
        guard let url = sleepingURL else { return }
        let page = internalPage
        load(url)
        internalPage = page
    }

    /// What to save for the next launch, or nil when there is nothing to come back to.
    var savedTab: SavedTab? {
        let url = displayURL.flatMap { $0.scheme == "http" || $0.scheme == "https" ? $0 : nil }
        guard url != nil || internalPage != nil else { return nil }
        return SavedTab(url: url, title: title, page: internalPage, isPinned: isPinned)
    }

    // MARK: - Navigation

    func load(_ url: URL) {
        cancelDialogs()
        sleepingURL = nil
        internalPage = nil
        loadError = nil
        pendingUpgrade = nil
        webView.load(URLRequest(url: url))
    }

    /// Loads whatever the user typed: a URL, a host name, a Capri page or a search.
    func load(userInput: String) {
        if let page = InternalPage(address: userInput) {
            open(page)
            return
        }
        guard let url = AddressResolver.url(for: userInput) else { return }
        load(url)
    }

    /// Shows one of Capri's own pages in this tab. Back returns to the web page underneath.
    func open(_ page: InternalPage) {
        webView.stopLoading()
        internalPage = page
    }

    /// Back works while a Capri page or an error shows over a web page, as well as through web history.
    var canGoBackOverall: Bool {
        if internalPage != nil { return url != nil }
        return loadError != nil || canGoBack
    }

    func goBack() {
        cancelDialogs()
        if internalPage != nil {
            internalPage = nil
        } else if loadError != nil {
            dismissError()
        } else {
            webView.goBack()
        }
    }

    func goForward() {
        cancelDialogs()
        internalPage = nil
        webView.goForward()
    }

    func reload() {
        cancelDialogs()
        if isLoading {
            pendingUpgrade = nil
            webView.stopLoading()
        } else if let failed = loadError?.url {
            load(failed)
        } else {
            webView.reload()
        }
    }

    /// Opens a site over http after HTTPS-Only couldn't reach it securely, for this tab only.
    func loadInsecurely(_ url: URL) {
        if let host = url.host { insecureHostsAllowed.insert(host) }
        load(url)
    }

    /// Leaves an error page: back to the previous page, or an empty tab.
    func dismissError() {
        loadError = nil
        // A page that never connected didn't replace the previous one, which is still there.
        if !failedBeforeConnecting, webView.canGoBack { webView.goBack() }
    }

    /// Applies the settings that live on the web view itself. Per-page settings
    /// (JavaScript, HTTPS, privacy signals) are applied to each navigation instead.
    func apply(_ settings: BrowserSettings) {
        webView.allowInspection(settings.webInspectorEnabled)
        applyZoom(settings)
        applyRuleLists(for: committedURL, settings)
        reader.apply(settings.readerStyle)
    }

    /// Attaches the rule lists, or takes them off where the user turned blocking off for a site.
    /// They only affect what loads from now on.
    private func applyRuleLists(for url: URL?, _ settings: BrowserSettings) {
        let blocks = url?.host.map(settings.blocksContent) ?? true
        let lists = blocks ? ruleLists : []
        guard !lists.elementsEqual(attachedLists, by: ===) else { return }
        attachedLists = lists
        reader.ruleLists = lists
        let controller = webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        lists.forEach(controller.add)
    }

    // MARK: - Reader Mode

    /// What is on screen: the article in Reader Mode, else the page.
    var visibleWebView: WKWebView { reader.webView ?? webView }

    /// Shows the page's article on its own, or goes back to the page. False when there is none.
    func toggleReader() async -> Bool {
        guard !reader.isActive else {
            reader.close()
            return true
        }
        return await reader.open(style: SettingsStore.shared.values.readerStyle)
    }

    // MARK: - Zoom and sound

    /// The site whose zoom applies: the page on screen, by host.
    private var zoomHost: String? {
        committedURL?.host.flatMap { $0.isEmpty ? nil : BrowserSettings.siteKey($0) }
    }

    /// Whether the page can be zoomed. Only sites have a zoom, which is remembered for them.
    var canZoom: Bool { isShowingWebPage && zoomHost != nil }

    var canZoomIn: Bool { canZoom && (reader.isActive ? style.size != ReaderStyle.sizes.last : zoom != PageZoom.levels.last) }
    var canZoomOut: Bool { canZoom && (reader.isActive ? style.size != ReaderStyle.sizes.first : zoom != PageZoom.levels.first) }
    var canResetZoom: Bool { canZoom && (reader.isActive ? style.size != ReaderStyle().size : zoom != 1) }

    /// In Reader Mode zooming changes the size of the text.
    private var style: ReaderStyle {
        get { SettingsStore.shared.values.readerStyle }
        set { SettingsStore.shared.values.readerStyle = newValue }
    }

    func zoomIn() { if reader.isActive { style.makeLarger() } else { setZoom(PageZoom.level(above: zoom)) } }
    func zoomOut() { if reader.isActive { style.makeSmaller() } else { setZoom(PageZoom.level(below: zoom)) } }
    func resetZoom() { if reader.isActive { style.size = ReaderStyle().size } else { setZoom(1) } }

    private func setZoom(_ level: Double) {
        guard canZoom, let host = zoomHost else { return }
        if let privateZoom {
            privateZoom.levels[host] = level
            onPrivateZoomChange?()
        } else {
            // Every open tab of the site follows when the settings change.
            SettingsStore.shared.values.setZoom(level, on: host)
        }
        applyZoom(SettingsStore.shared.values)
    }

    func applyZoom(_ settings: BrowserSettings) {
        let level = zoomHost.map { privateZoom?.levels[$0] ?? settings.zoom(on: $0) } ?? 1
        if webView.pageZoom != level { webView.pageZoom = level }
        if zoom != level { zoom = level }
    }

    var canMute: Bool { webView.supportsMuting }

    func toggleMuted() {
        isMuted.toggle()
        webView.setSoundMuted(isMuted)
    }

    // MARK: - Closing

    private(set) var isClosed = false

    /// Stops everything the page is doing and answers whatever it is waiting for, so the tab
    /// and its web view can be freed. The tab can't be used afterwards.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        cancelPermissionRequests()
        cancelDialogs()
        iconTask?.cancel()
        audioObserver = nil
        webView.stopLoading()
        stopCapture()
        webView.pauseAllMediaPlayback {}
        // WebKit keeps the controller alive for as long as it has a message handler.
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        if hasPostedNotifications { WebNotifications.shared.forget(self) }
    }

    // MARK: - Permissions

    /// Settles a request from saved settings, or queues it for Capri's prompt.
    private func requestPermission(host: String, kinds: [PermissionKind], decide: @escaping (Bool) -> Void) {
        guard !host.isEmpty else { return decide(false) }
        // A closed tab can't show a prompt, so nothing would ever answer it.
        guard !isClosed else { return decide(false) }
        if let request = PermissionPolicy.evaluate(host: host, kinds: kinds, isPrivate: isPrivate, decide: decide) {
            enqueue(request)
        }
    }

    private func enqueue(_ request: PermissionRequest) {
        permissionRequests.append(request)
    }

    /// Answers the prompt on screen.
    func answer(_ request: PermissionRequest, allowed: Bool, remember: Bool) {
        request.answer(allowed, remember: remember && !isPrivate)
        permissionRequests.removeAll { $0.id == request.id }
    }

    /// A new page cancels questions the old one asked.
    private func cancelPermissionRequests() {
        permissionRequests.forEach { $0.cancel() }
        permissionRequests.removeAll()
    }

    /// Sites allowed to notify without saving the answer (private windows, or Remember off).
    private var notificationHostsAllowedThisSession: Set<String> = []

    private var hasPostedNotifications = false

    /// Stops the camera and microphone.
    func stopCapture() {
        webView.setCameraCaptureState(.none)
        webView.setMicrophoneCaptureState(.none)
    }

    /// Messages from the Notification script.
    func handleNotificationMessage(_ message: WKScriptMessage) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any], let action = body["action"] as? String else {
            return (nil, "Bad message")
        }
        let host = BrowserSettings.siteKey(message.frameInfo.securityOrigin.host)
        let settings = SettingsStore.shared.values
        switch action {
        case "request":
            let allowed: Bool = await withCheckedContinuation { continuation in
                requestPermission(host: host, kinds: [.notifications]) { allowed in
                    continuation.resume(returning: allowed)
                }
            }
            if allowed { notificationHostsAllowedThisSession.insert(host) }
            return (allowed ? "granted" : "denied", nil)
        case "show":
            let allowed = (!isPrivate && settings.decision(for: .notifications, host: host) == .allow)
                || (settings.allowNotifications && notificationHostsAllowedThisSession.contains(host))
            guard allowed, !isClosed else { return (false, nil) }
            hasPostedNotifications = true
            let ok = await WebNotifications.shared.post(
                title: body["title"] as? String ?? "",
                body: body["body"] as? String ?? "",
                tag: (body["tag"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                host: host,
                id: body["id"] as? String ?? UUID().uuidString,
                tab: self
            )
            return (ok, nil)
        case "close":
            if hasPostedNotifications, let id = body["id"] as? String {
                WebNotifications.shared.close(notificationID: id, from: self)
            }
            return (nil, nil)
        default:
            return (nil, nil)
        }
    }

    // MARK: - Dialogs

    private func show(_ kind: PageDialog.Kind, message: String, frame: WKFrameInfo,
                      answer: @escaping (_ accepted: Bool, _ text: String) -> Void) {
        guard !isClosed, !stopsDialogs else { return answer(false, "") }
        dialogs.append(PageDialog(kind: kind, message: message, host: frame.securityOrigin.host,
                                  isRepeated: hasShownDialog, handler: answer))
        hasShownDialog = true
    }

    /// Answers the dialog on screen. With `stopMore`, the page's later dialogs are cancelled
    /// without being shown, until another page loads.
    func answer(_ dialog: PageDialog, accepted: Bool, text: String, stopMore: Bool) {
        if stopMore { stopsDialogs = true }
        dialogs.removeAll { $0.id == dialog.id }
        dialog.answer(accepted, text: text)
        if stopMore { cancelDialogs() }
    }

    private func cancelDialogs() {
        let waiting = dialogs
        dialogs.removeAll()
        waiting.forEach { $0.answer(false) }
    }

    // MARK: - Private

    private func observeWebView() {
        observations = [
            webView.observe(\.title, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.title = webView.title ?? ""
                    if let visit = self.currentVisit, visit.url == webView.url {
                        HistoryStore.shared.updateTitle(self.title, for: visit.id)
                    }
                }
            },
            webView.observe(\.url, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.url?.host != webView.url?.host { self.forgetIcon() }
                    self.url = webView.url
                    self.recordInPageNavigation()
                }
            },
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.canGoBack = webView.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.canGoForward = webView.canGoForward }
            },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.isLoading = webView.isLoading }
            },
            webView.observe(\.hasOnlySecureContent, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.hasOnlySecureContent = webView.hasOnlySecureContent }
            },
            webView.observe(\.cameraCaptureState, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.isUsingCamera = webView.cameraCaptureState != .none }
            },
            webView.observe(\.microphoneCaptureState, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.isUsingMicrophone = webView.microphoneCaptureState != .none }
            },
            webView.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.estimatedProgress = webView.estimatedProgress }
            },
        ]
    }

    /// Asks the page for its icons, falling back to `/favicon.ico`.
    private func refreshFavicon() {
        webView.evaluateJavaScript(SiteIcon.script, in: nil, in: ClickedElement.world) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self, let page = self.url, page.scheme == "http" || page.scheme == "https" else { return }
                self.loadIcon(from: SiteIcon.ranked(SiteIcon.candidates(from: try? result.get()), page: page), forPageAt: page)
            }
        }
    }

    /// Shows the first of the addresses that turns out to be an image.
    private func loadIcon(from addresses: [URL], forPageAt page: URL) {
        guard addresses != iconURLs else { return }
        iconTask?.cancel()
        iconURLs = addresses
        let generation = BrowsingData.iconGeneration
        iconTask = Task { [weak self, isPrivate] in
            var data: Data?
            for address in addresses where data == nil && !Task.isCancelled {
                data = await SiteIconLoader.data(at: address)
            }
            guard !Task.isCancelled, let self else { return }
            // A page that names no icon of its own gets the one saved for its site.
            self.iconData = data ?? FaviconStore.shared.iconData(for: page)
            // Keep a copy for history and bookmarks, except in private windows.
            if !isPrivate, let data, generation == BrowsingData.iconGeneration {
                FaviconStore.shared.save(data, forPageAt: page)
            }
        }
    }

    private func forgetIcon() {
        iconTask?.cancel()
        iconTask = nil
        iconURLs = []
        iconData = nil
    }
}

// MARK: - WKNavigationDelegate

extension BrowserTab: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        let settings = SettingsStore.shared.values
        let url = navigationAction.request.url
        if let url, let scheme = url.scheme, !WKWebView.handlesURLScheme(scheme) {
            decisionHandler(.cancel, preferences)
            openExternally(url, for: navigationAction)
            return
        }
        preferences.allowsContentJavaScript = settings.javaScriptEnabled
        let policy: WKNavigationActionPolicy = navigationAction.shouldPerformDownload && downloads != nil ? .download : .allow

        #if compiler(>=6.0.3)
        if #available(macOS 15.2, iOS 18.2, *) {
            // HTTPS-Only: upgrade http pages to https, and warn before falling back to http.
            // Pages asked for over https keep WebKit's strict handling, so a bad certificate
            // ends at Capri's error page rather than a choice to continue over http.
            // Local addresses are left alone, since they rarely have certificates.
            let isLocal = url.map(AddressResolver.isLocalAddress) ?? false
            let allowedInsecure = url?.host.map { insecureHostsAllowed.contains($0) } ?? false
            if url?.scheme == "http", settings.httpsOnly, !isLocal, !allowedInsecure {
                preferences.preferredHTTPSNavigationPolicy = .userMediatedFallbackToHTTP
                if navigationAction.targetFrame?.isMainFrame ?? true { pendingUpgrade = url }
            } else {
                preferences.preferredHTTPSNavigationPolicy = .keepAsRequested
            }
        }
        #endif
        #if compiler(>=6.4)
        if #available(macOS 27.0, iOS 27.0, *) {
            preferences.globalPrivacyControlEnabled = settings.globalPrivacyControl
        }
        if #available(macOS 26.4, iOS 26.4, *), settings.enhancedSecurity {
            // No JavaScript JIT and stronger memory protection, in separate web processes.
            preferences.securityRestrictionMode = .maximizeCompatibility
        }
        #endif
        let isNewPage = policy == .allow && navigationAction.targetFrame?.isMainFrame == true
        guard let whenReady else { return decisionHandler(policy, preferences) }
        Task {
            await whenReady()
            if isNewPage { applyRuleLists(for: url, SettingsStore.shared.values) }
            decisionHandler(policy, preferences)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        let disposition = (navigationResponse.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition") ?? ""
        let isAttachment = disposition.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment")
        let isDownload = downloads != nil && (isAttachment || !navigationResponse.canShowMIMEType)
        decisionHandler(isDownload ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        begin(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        begin(download)
    }

    /// Downloads a link or an image from the page. With `chooseDestination`, the user picks where.
    func download(_ url: URL, chooseDestination: ((String) async -> URL?)? = nil) {
        var request = URLRequest(url: url)
        // Some sites only serve their images to their own pages. As usual, others see the site only.
        if let page = webView.url, let scheme = page.scheme, let host = page.host, scheme == url.scheme {
            request.setValue("\(scheme)://\(host)/", forHTTPHeaderField: "Referer")
        }
        webView.startDownload(using: request) { [weak self] download in
            self?.downloads?.add(download, chooseDestination: chooseDestination)
        }
    }

    private func begin(_ download: WKDownload) {
        applyRuleLists(for: committedURL, SettingsStore.shared.values)
        downloads?.add(download)
        if isOpenedByPage && committedURL == nil { onRequestClose?() }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadError = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        show(error, beforeConnecting: true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        show(error, beforeConnecting: false)
    }

    /// Hands a link WebKit can't open to the app it is for. A frame can only do this on a click.
    private func openExternally(_ url: URL, for action: WKNavigationAction) {
        let isClick = action.navigationType == .linkActivated
        guard isClick || action.targetFrame?.isMainFrame != false else { return }
        let host = action.sourceFrame.securityOrigin.host
        onOpenExternalURL?(url, host.isEmpty ? nil : host, isClick)
    }

    private func show(_ error: Error, beforeConnecting: Bool) {
        let error = error as NSError
        // Stopped loads and downloads aren't failures worth a page.
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain" && (error.code == 102 || error.code == 204) { return }
        let failingURL = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? url
        let upgrade = pendingUpgrade?.host == failingURL?.host ? pendingUpgrade : nil
        failedBeforeConnecting = beforeConnecting
        if beforeConnecting { applyRuleLists(for: committedURL, SettingsStore.shared.values) }
        loadError = LoadError(error: error, url: failingURL, upgradedFrom: upgrade)
        pendingUpgrade = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        committedURL = webView.url
        blocked.reset()
        reader.reset()
        applyZoom(SettingsStore.shared.values)
        pendingUpgrade = nil
        currentVisit = nil
        find.close()
        cancelPermissionRequests()
        cancelDialogs()
        hasShownDialog = false
        stopsDialogs = false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        refreshFavicon()
        recordVisit()
        Task { await reader.check() }
    }

    private func recordVisit() {
        guard !isPrivate, let url, url.scheme == "http" || url.scheme == "https" else {
            currentVisit = nil
            return
        }
        currentVisit = (HistoryStore.shared.recordVisit(url: url, title: title), url)
        visitedItem = webView.backForwardList.currentItem
    }

    /// Sites that change pages without loading (`history.pushState`) never finish a load, so
    /// their visits are recorded when the address changes.
    private func recordInPageNavigation() {
        guard let visit = currentVisit, !webView.isLoading, let url = webView.url, url != visit.url else { return }
        committedURL = url
        let isSamePage = url.withoutFragment == visit.url.withoutFragment
        if isSamePage || webView.backForwardList.currentItem === visitedItem {
            // A jump within the page, or the page tidying up its own address.
            currentVisit = (visit.id, url)
            return
        }
        reader.reset()
        // The title still belongs to the previous page, and usually changes a moment later.
        let id = HistoryStore.shared.recordVisit(url: url, title: "")
        currentVisit = (id, url)
        visitedItem = webView.backForwardList.currentItem
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.currentVisit?.id == id else { return }
            Task { await self.reader.check() }
            HistoryStore.shared.updateTitle(self.title, for: id)
        }
    }
}

// MARK: - WKUIDelegate

extension BrowserTab: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        onRequestNewTab?(configuration, navigationAction)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor () -> Void
    ) {
        show(.alert, message: message, frame: frame) { _, _ in completionHandler() }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (Bool) -> Void
    ) {
        show(.confirm, message: message, frame: frame) { accepted, _ in completionHandler(accepted) }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (String?) -> Void
    ) {
        show(.prompt(defaultText: defaultText ?? ""), message: prompt, frame: frame) { accepted, text in
            completionHandler(accepted ? text : nil)
        }
    }

    #if os(iOS)
    /// Adds opening in a tab to the menu of a link that is pressed for a while.
    func webView(
        _ webView: WKWebView,
        contextMenuConfigurationForElement element: WKContextMenuElementInfo,
        completionHandler: @escaping @MainActor (UIContextMenuConfiguration?) -> Void
    ) {
        guard let url = element.linkURL, let scheme = url.scheme, WKWebView.handlesURLScheme(scheme), let store else {
            return completionHandler(nil)
        }
        completionHandler(UIContextMenuConfiguration(actionProvider: { suggested in
            let open = UIAction(title: "Open in New Tab", image: UIImage(systemName: "plus.square")) { _ in
                store.newTab(url: url)
            }
            let background = UIAction(title: "Open in Background", image: UIImage(systemName: "square.on.square")) { _ in
                store.newTab(url: url, select: false)
            }
            return UIMenu(children: [open, background] + suggested)
        }))
    }
    #endif

    #if os(macOS)
    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor ([URL]?) -> Void
    ) {
        guard let onChooseFiles else { return completionHandler(nil) }
        onChooseFiles(parameters, completionHandler)
    }
    #endif

    func webViewDidClose(_ webView: WKWebView) {
        onRequestClose?()
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        let kinds: [PermissionKind]
        switch type {
        case .camera: kinds = [.camera]
        case .microphone: kinds = [.microphone]
        case .cameraAndMicrophone: kinds = [.camera, .microphone]
        @unknown default: kinds = [.camera, .microphone]
        }
        requestPermission(host: origin.host, kinds: kinds) { allowed in
            decisionHandler(allowed ? .grant : .deny)
        }
    }

    #if compiler(>=6.4)
    @available(macOS 27.0, iOS 27.0, *)
    func webView(
        _ webView: WKWebView,
        requestGeolocationPermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        requestPermission(host: origin.host, kinds: [.location]) { allowed in
            decisionHandler(allowed ? .grant : .deny)
        }
    }
    #endif
}

/// A page that couldn't be loaded, and why, in words for the error page.
struct LoadError: Equatable {
    let url: URL?
    private(set) var title: String
    private(set) var message: String
    /// The http address HTTPS-Only upgraded, which the user may open anyway, knowingly.
    private(set) var insecureURL: URL?
    /// The site's identity couldn't be verified. Capri never offers to continue anyway.
    let isCertificateProblem: Bool
    let code: Int

    /// An error for a page HTTPS-Only upgraded from `upgradedFrom`, if any. The http page is only
    /// offered when the site is what failed, not when this device is offline.
    init(error: NSError, url: URL?, upgradedFrom httpURL: URL?) {
        self.init(error: error, url: url)
        let unreachable: Set<Int> = [
            NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed,
            NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed,
        ]
        if let httpURL, !(error.domain == NSURLErrorDomain && unreachable.contains(error.code)) {
            offerInsecure(httpURL)
        }
    }

    private mutating func offerInsecure(_ url: URL) {
        insecureURL = url
        let host = url.host ?? "This site"
        title = "This Site Doesn't Support a Secure Connection"
        message = "HTTPS-Only mode tried to open \(host) over an encrypted connection, but the site doesn't offer one. If you continue, others on your network could see or change what you view and send. Don't enter passwords or payment details."
    }

    init(error: NSError, url: URL?) {
        self.url = url
        code = error.code
        let host = url?.host ?? "This site"
        let certificateCodes: Set<Int> = [
            NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
            NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid,
            NSURLErrorClientCertificateRejected, NSURLErrorClientCertificateRequired,
            NSURLErrorSecureConnectionFailed,
        ]
        isCertificateProblem = error.domain == NSURLErrorDomain && certificateCodes.contains(error.code)

        switch (error.domain, error.code) {
        case (NSURLErrorDomain, NSURLErrorServerCertificateHasBadDate):
            title = "This Connection Isn't Private"
            message = "The certificate for \(host) has expired or isn't valid yet, so Capri can't confirm the site is who it says it is. Someone could be trying to read or change what you send."
        case (NSURLErrorDomain, NSURLErrorServerCertificateUntrusted),
             (NSURLErrorDomain, NSURLErrorServerCertificateHasUnknownRoot),
             (NSURLErrorDomain, NSURLErrorServerCertificateNotYetValid):
            title = "This Connection Isn't Private"
            message = "\(host) presented a certificate that isn't trusted, so Capri can't confirm the site is who it says it is. Someone could be pretending to be \(host) to steal passwords or other information."
        case (NSURLErrorDomain, NSURLErrorSecureConnectionFailed),
             (NSURLErrorDomain, NSURLErrorClientCertificateRejected),
             (NSURLErrorDomain, NSURLErrorClientCertificateRequired):
            title = "Can't Connect Securely"
            message = "Capri couldn't set up a secure connection to \(host). The site may use outdated security that Capri doesn't allow."
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet):
            title = "You're Not Connected to the Internet"
            message = "Check your Wi-Fi or network connection, then try again."
        case (NSURLErrorDomain, NSURLErrorCannotFindHost), (NSURLErrorDomain, NSURLErrorDNSLookupFailed):
            title = "Can't Find This Site"
            message = "Capri can't find the server \(host). Check the address for typos."
        case (NSURLErrorDomain, NSURLErrorTimedOut):
            title = "This Site Took Too Long to Respond"
            message = "\(host) didn't answer in time. It may be down or busy."
        case (NSURLErrorDomain, NSURLErrorCannotConnectToHost):
            title = "Can't Connect to This Site"
            message = "\(host) refused the connection."
        default:
            title = "Can't Open This Page"
            message = error.localizedDescription
        }
    }
}

private extension URL {
    var withoutFragment: String { absoluteString.components(separatedBy: "#")[0] }
}
