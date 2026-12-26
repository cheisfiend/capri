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
    /// The address to show and to act on: the page on screen, or the one the user just asked for.
    /// A page that starts a load by itself doesn't change it until the new page has connected, so
    /// it can't put another site's name over its own content.
    @Published private(set) var url: URL? {
        didSet {
            guard url != oldValue else { return }
            if url?.host != oldValue?.host { forgetIcon() }
            onSessionChange?()
        }
    }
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

    /// Servers asking for a name and password; the first is on screen.
    @Published private(set) var signInRequests: [SignInRequest] = []

    /// Why the last page failed to load, shown in place of the page until the next load.
    @Published private(set) var loadError: LoadError?
    /// The address of the page actually on screen. Unlike `url`, it never changes until a
    /// new page has connected, so the lock never shows for a page that hasn't been verified.
    @Published private(set) var committedURL: URL?

    /// Whether the user, and not the page, asked for the load that hasn't connected yet.
    private var isUserLoadPending = false
    private var userNavigation: WKNavigation?
    /// Whether Capri asked WebKit for a load that hasn't started yet.
    private var isLoadRequested = false
    /// The address the user asked for, to tell it from where a page or a redirect leads.
    private var requestedURL: URL?
    /// The load that hasn't connected yet, whoever started it.
    private var provisionalNavigation: WKNavigation?
    /// When the page's process last ended unexpectedly.
    private var lastProcessEnd: Date?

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

    /// Asked to open a link for another app, such as an email address.
    var onOpenExternalURL: (@MainActor (_ url: URL, _ source: ExternalLinkSource) -> Void)?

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
        didSet { applyRuleLists(for: committedURL, stores.settings.values) }
    }
    private(set) var attachedLists: [WKContentRuleList] = []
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

    /// Whether the user can see the page, in the window's one pane or two.
    private var isOnScreen: Bool { store?.isOnScreen(self) ?? true }

    /// Makes each tab's web view. The macOS app sets its own, which has Capri's context menu.
    static var makeWebView: (WKWebViewConfiguration) -> WKWebView = { WKWebView(frame: .zero, configuration: $0) }

    private let stores: BrowserStores

    /// - Parameter stores: Where settings, history and icons are kept; the app's own by default.
    init(configuration: WKWebViewConfiguration, url: URL? = nil, isPrivate: Bool = false, stores: BrowserStores? = nil) {
        let stores = stores ?? .shared
        self.stores = stores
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
        apply(stores.settings.values)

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
            guard let self else { return }
            if let scheme = url.scheme, !WKWebView.handlesURLScheme(scheme) {
                // The page wrote the link, so it is confirmed like any other in a page.
                self.onOpenExternalURL?(url, .page(host: self.committedURL?.host, isClick: true))
            } else if inNewTab {
                self.store?.newTab(url: url, select: false)
            } else {
                self.load(url, isUserLoad: false)
            }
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
        iconData = stores.icons.iconData(for: url)
    }

    /// Loads a restored tab's page, the first time it is selected.
    func wake() {
        guard let url = sleepingURL else { return }
        let page = internalPage
        if webView.backForwardList.currentItem != nil {
            // The page was open before; loading it anew would add it to the tab's history again.
            sleepingURL = nil
            startUserLoad { webView.reload() }
        } else {
            load(url)
        }
        internalPage = page
    }

    /// What to save for the next launch, or nil when there is nothing to come back to.
    var savedTab: SavedTab? {
        let url = displayURL.flatMap { $0.scheme == "http" || $0.scheme == "https" ? $0 : nil }
        guard url != nil || internalPage != nil else { return nil }
        return SavedTab(url: url, title: title, page: internalPage, isPinned: isPinned)
    }

    // MARK: - Navigation

    func load(_ url: URL) { load(url, isUserLoad: true) }

    /// - Parameter isUserLoad: False for an address that a page chose.
    private func load(_ url: URL, isUserLoad: Bool) {
        cancelDialogs()
        sleepingURL = nil
        internalPage = nil
        loadError = nil
        pendingUpgrade = nil
        typedAddress = nil
        if isUserLoad {
            startUserLoad(of: url) { webView.load(URLRequest(url: url)) }
        } else {
            isLoadRequested = true
            webView.load(URLRequest(url: url))
        }
    }

    /// Starts a load whose address may be shown right away, since the user asked for it.
    private func startUserLoad(of address: URL? = nil, _ start: () -> WKNavigation?) {
        (isUserLoadPending, isLoadRequested) = (true, true)
        requestedURL = address
        userNavigation = start()
        if userNavigation == nil { (isUserLoadPending, isLoadRequested) = (false, false) }
        updateAddress()
    }

    /// Works out `url` from what is on screen and what is loading.
    private func updateAddress() {
        let address = isUserLoadPending ? webView.url ?? committedURL : committedURL ?? webView.url
        let shown = address ?? sleepingURL
        if url != shown { url = shown }
    }

    /// Called when WebKit's address changes: a load started, or the page changed its own address.
    private func webViewAddressChanged(isSettled: Bool = false) {
        updateAddress()
        guard provisionalNavigation == nil, let page = committedURL, let url = webView.url, url != page,
              SiteOrigin(url) == SiteOrigin(page) else { return }
        if webView.isLoading {
            // Either a load that is about to start, or a page changing its address while parts of
            // it still load. By the next turn a load has started.
            guard isSettled else {
                return DispatchQueue.main.async { [weak self] in self?.webViewAddressChanged(isSettled: true) }
            }
            if isLoadRequested { return }
        }
        isUserLoadPending = false
        pageChangedAddress(to: url)
        updateAddress()
    }

    /// Loads whatever the user typed: a URL, a host name, a Capri page or a search.
    func load(userInput: String) {
        if let page = InternalPage(address: userInput) {
            open(page)
            return
        }
        guard let url = stores.settings.values.url(for: userInput) else { return }
        load(url)
        if AddressResolver.address(for: userInput) == url { typedAddress = userInput.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// What the user typed to get here, in case it turns out not to be a site.
    private var typedAddress: String?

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
            startUserLoad { webView.goBack() }
        }
    }

    func goForward() {
        cancelDialogs()
        internalPage = nil
        startUserLoad { webView.goForward() }
    }

    /// Stops loading. The page on screen stays as far as it got.
    func stop() {
        cancelDialogs()
        cancelSignIns()
        pendingUpgrade = nil
        webView.stopLoading()
        // WebKit says nothing about a load that hadn't started yet, and still counts it as loading.
        if provisionalNavigation == nil {
            isLoading = false
            loadingStopped()
        }
    }

    func reload() {
        cancelDialogs()
        if let failed = loadError?.url {
            load(failed)
        } else if isLoading, isUserLoadPending, let requestedURL {
            // The page asked for hasn't arrived yet, and is the one to try again.
            load(requestedURL)
        } else {
            startUserLoad { webView.reload() }
        }
    }

    /// Loads the page and everything in it again, whatever is in the cache.
    func reloadWithoutCache() {
        guard loadError == nil, committedURL != nil, !isUserLoadPending else { return reload() }
        cancelDialogs()
        startUserLoad { webView.reloadFromOrigin() }
    }

    /// What the button in the panel does, which shows a cross while the page loads.
    func reloadOrStop() { if isLoading { stop() } else { reload() } }

    /// Opens a site over http after HTTPS-Only couldn't reach it securely, for this tab only.
    func loadInsecurely(_ url: URL) {
        if let host = url.host { insecureHostsAllowed.insert(host) }
        load(url)
    }

    /// Leaves an error page: back to the previous page, or an empty tab.
    func dismissError() {
        loadError = nil
        // A page that never connected didn't replace the previous one, which is still there.
        if !failedBeforeConnecting, webView.canGoBack { startUserLoad { webView.goBack() } }
    }

    /// Applies the settings that live on the web view itself. Per-page settings
    /// (JavaScript, HTTPS, privacy signals) are applied to each navigation instead.
    func apply(_ settings: BrowserSettings) {
        webView.allowInspection(settings.webInspectorEnabled)
        applyZoom(settings)
        applyRuleLists(for: committedURL, settings)
        reader.apply(settings.readerStyle)
        // An answer saved since, or a refusal for every site, replaces one given for this visit.
        notificationSitesAllowedThisVisit = notificationSitesAllowedThisVisit.filter {
            settings.sitePermissions[$0.key]?[.notifications] == nil || isPrivate
        }
        if settings.privateDecision(for: .notifications) == .deny { notificationSitesAllowedThisVisit = [] }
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
        return await reader.open(style: stores.settings.values.readerStyle)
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
        get { stores.settings.values.readerStyle }
        set { stores.settings.values.readerStyle = newValue }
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
            stores.settings.values.setZoom(level, on: host)
        }
        applyZoom(stores.settings.values)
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
        cancelSignIns()
        reader.close()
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
    private func requestPermission(origin: SiteOrigin?, kinds: [PermissionKind], decide: @escaping (Bool) -> Void) {
        // A closed tab can't show a prompt, so nothing would ever answer it.
        guard let origin, !isClosed else { return decide(false) }
        if let request = PermissionPolicy.evaluate(origin: origin, kinds: kinds, isPrivate: isPrivate, settings: stores.settings, decide: decide) {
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

    /// Sites allowed to notify without saving the answer (private windows, or Remember off), until
    /// the tab goes to another site.
    private var notificationSitesAllowedThisVisit: Set<SiteOrigin> = []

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
        // The page can call this without the script Capri gave it, so nothing it says is trusted:
        // the frame's site, its encryption and the user's click are all checked here.
        guard let origin = SiteOrigin(message.frameInfo.securityOrigin), origin.isTrustworthy,
              message.frameInfo.isMainFrame || origin == SiteOrigin(committedURL) else { return ("denied", nil) }
        switch action {
        case "request":
            guard await ClickedElement.hadRecentGesture(in: message.frameInfo, of: webView) else { return ("default", nil) }
            guard !permissionRequests.contains(where: { $0.kinds == [.notifications] }) else { return ("default", nil) }
            let allowed: Bool = await withCheckedContinuation { continuation in
                requestPermission(origin: origin, kinds: [.notifications]) { allowed in
                    continuation.resume(returning: allowed)
                }
            }
            if allowed, !isClosed, isPrivate || stores.settings.values.decision(for: .notifications, origin: origin) != .allow {
                notificationSitesAllowedThisVisit.insert(origin)
            }
            return (allowed ? "granted" : "denied", nil)
        case "show":
            guard mayNotify(origin), !isClosed else { return (false, nil) }
            hasPostedNotifications = true
            let ok = await WebNotifications.shared.post(
                title: body["title"] as? String ?? "",
                body: body["body"] as? String ?? "",
                tag: (body["tag"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                host: origin.title,
                id: body["id"] as? String ?? UUID().uuidString,
                isSilent: body["silent"] as? Bool ?? false,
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

    /// Whether a site may show notifications from this tab right now.
    func mayNotify(_ origin: SiteOrigin) -> Bool {
        let settings = stores.settings.values
        if !isPrivate {
            switch settings.decision(for: .notifications, origin: origin) {
            case .allow: return true
            case .deny: return false
            case .ask: break
            }
        }
        return settings.privateDecision(for: .notifications) != .deny && notificationSitesAllowedThisVisit.contains(origin)
    }

    // MARK: - Signing in to a server

    private func cancelSignIns() {
        let waiting = signInRequests
        signInRequests.removeAll()
        waiting.forEach { $0.cancel() }
    }

    /// Answers the sign-in prompt on screen.
    func signIn(_ request: SignInRequest, user: String, password: String) {
        signInRequests.removeAll { $0.id == request.id }
        request.signIn(user: user, password: password)
    }

    func declineSignIn(_ request: SignInRequest) {
        signInRequests.removeAll { $0.id == request.id }
        request.decline()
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
                    // Without its process WebKit has no title for the page either.
                    if webView.url == nil, self.url != nil { return }
                    self.title = webView.title ?? ""
                    if let visit = self.currentVisit {
                        self.stores.history.updateTitle(self.title, for: visit.id)
                    }
                }
            },
            webView.observe(\.url, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated {
                    self?.webViewAddressChanged()
                }
            },
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.canGoBack = webView.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated { self?.canGoForward = webView.canGoForward }
            },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] webView, _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isLoading = webView.isLoading
                    if !webView.isLoading { self.loadingStopped() }
                }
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
                guard let self, let page = self.committedURL, page.scheme == "http" || page.scheme == "https" else { return }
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
                guard await self?.mayLoadIcon(at: address, forPageAt: page) == true else { continue }
                data = await SiteIconLoader.data(at: address)
            }
            guard !Task.isCancelled, let self else { return }
            // A page that names no icon of its own gets the one saved for its site.
            self.iconData = data ?? stores.icons.iconData(for: page)
            // Keep a copy for history and bookmarks, except in private windows.
            if !isPrivate, let data, generation == BrowsingData.iconGeneration {
                stores.icons.save(data, forPageAt: page)
            }
        }
    }

    /// Whether the block lists let the page have an icon from another site. Capri fetches icons
    /// itself, where the lists don't reach, so the page has to manage to load it first.
    private func mayLoadIcon(at address: URL, forPageAt page: URL) async -> Bool {
        guard !attachedLists.isEmpty, address.scheme != "data", !address.isSameSite(as: page) else { return true }
        let result = try? await webView.callAsyncJavaScript(SiteIcon.probe, arguments: ["address": address.absoluteString],
                                                            in: nil, contentWorld: ClickedElement.world)
        return result as? Bool == true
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
        let settings = stores.settings.values
        let url = navigationAction.request.url
        if let url, let scheme = url.scheme, !WKWebView.handlesURLScheme(scheme) {
            // First, since the answer ends the load and with it who asked for it.
            openExternally(url, for: navigationAction)
            decisionHandler(.cancel, preferences)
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
            if isNewPage { applyRuleLists(for: url, stores.settings.values) }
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
        if let page = committedURL, let scheme = page.scheme, let host = page.host, scheme == url.scheme {
            request.setValue("\(scheme)://\(host)/", forHTTPHeaderField: "Referer")
        }
        webView.startDownload(using: request) { [weak self] download in
            self?.downloads?.add(download, chooseDestination: chooseDestination)
        }
    }

    private func begin(_ download: WKDownload) {
        applyRuleLists(for: committedURL, stores.settings.values)
        downloads?.add(download)
        if isOpenedByPage && committedURL == nil { onRequestClose?() }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadError = nil
        cancelSignIns()
        provisionalNavigation = navigation
        isLoadRequested = false
        isUserLoadPending = navigation != nil && navigation === userNavigation
        // A load it replaced may just have put back the lists of the page on screen.
        applyRuleLists(for: webView.url, stores.settings.values)
        updateAddress()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadEnded(navigation)
        show(error, beforeConnecting: true)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        show(error, beforeConnecting: false)
    }

    /// Forgets a load that connected or failed, unless another has taken its place already.
    private func loadEnded(_ navigation: WKNavigation?) {
        if navigation == nil || navigation === provisionalNavigation {
            provisionalNavigation = nil
            cancelSignIns()
        }
        if navigation == nil || navigation === userNavigation {
            userNavigation = nil
            isUserLoadPending = false
        }
        updateAddress()
    }

    /// Nothing is loading any more, whether it finished, failed, or was stopped before it began.
    private func loadingStopped() {
        // What is on screen now stays there, so its own lists apply again.
        applyRuleLists(for: committedURL, stores.settings.values)
        (isUserLoadPending, isLoadRequested) = (false, false)
        updateAddress()
    }

    /// Asks for the name and password when a page's own server wants them. Certificates keep
    /// WebKit's strict checks, and so does everything else.
    func webView(
        _ webView: WKWebView,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        // Pictures and frames from elsewhere could otherwise fish for passwords on any page.
        let host = challenge.protectionSpace.host
        let isPagesOwn = host == webView.url?.host || host == committedURL?.host
        let isAnswered = challenge.previousFailureCount == 0 && challenge.proposedCredential?.hasPassword == true
        guard !isClosed, isPagesOwn, !isAnswered, let request = SignInRequest(challenge, answer: completionHandler) else {
            return completionHandler(.performDefaultHandling, nil)
        }
        if !signInRequests.contains(where: { $0.joins(request) }) { signInRequests.append(request) }
    }

    /// The page's process ended: it crashed, or the system needed its memory.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard !isClosed, let address = url ?? committedURL else { return }
        cancelPermissionRequests()
        cancelDialogs()
        cancelSignIns()
        find.close()
        reader.reset()
        (userNavigation, provisionalNavigation) = (nil, nil)
        (isUserLoadPending, isLoadRequested) = (false, false)
        currentVisit = nil
        let endedJustBefore = lastProcessEnd.map { Date.now.timeIntervalSince($0) < 60 } ?? false
        lastProcessEnd = .now
        if endedJustBefore {
            // Loading it again and again would only keep the computer busy.
            failedBeforeConnecting = false
            loadError = LoadError(endedPage: address)
        } else {
            // A tab nobody is looking at loads again once it is selected, like a restored one.
            sleepingURL = address
            committedURL = nil
            updateAddress()
            if isOnScreen { wake() }
        }
    }

    /// Hands a link WebKit can't open to the app it is for. A frame can only do this on a click.
    private func openExternally(_ url: URL, for action: WKNavigationAction) {
        let isClick = action.navigationType == .linkActivated
        guard isClick || action.targetFrame?.isMainFrame != false else { return }
        if isUserLoadPending, !isClick, url == requestedURL {
            onOpenExternalURL?(url, .user)
        } else {
            // A frame without a site of its own, such as a sandboxed one, speaks for its page. A
            // typed address that leads to another app speaks for the site that was typed.
            let host = action.sourceFrame.securityOrigin.host
            let page = isUserLoadPending ? requestedURL : committedURL
            let asks = host.isEmpty || (isUserLoadPending && !isClick) ? page?.host : host
            onOpenExternalURL?(url, .page(host: asks, isClick: isClick))
        }
    }

    private func show(_ error: Error, beforeConnecting: Bool) {
        let error = error as NSError
        // Stopped loads and downloads aren't failures worth a page.
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain" && (error.code == 102 || error.code == 204) { return }
        let failingURL = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? url
        let upgrade = pendingUpgrade?.host == failingURL?.host ? pendingUpgrade : nil
        failedBeforeConnecting = beforeConnecting
        loadError = LoadError(error: error, url: failingURL, upgradedFrom: upgrade)
        if let typedAddress, [NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed].contains(error.code) {
            loadError?.offerSearch(for: typedAddress)
        }
        pendingUpgrade = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        let isAnotherSite = SiteOrigin(webView.url) != SiteOrigin(committedURL)
        committedURL = webView.url
        loadEnded(navigation)
        // A redirect can end at a site with other settings than the one asked for.
        applyRuleLists(for: committedURL, stores.settings.values)
        if isAnotherSite { notificationSitesAllowedThisVisit = [] }
        blocked.reset()
        reader.reset()
        applyZoom(stores.settings.values)
        pendingUpgrade = nil
        find.close()
        cancelPermissionRequests()
        cancelDialogs()
        hasShownDialog = false
        stopsDialogs = false
        recordVisit()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        refreshFavicon()
        Task { await reader.check() }
    }

    /// Adds the page to the history as soon as it connects. Its title follows when it arrives, so
    /// a page the user leaves while pictures are still loading is remembered too.
    private func recordVisit() {
        visitedItem = webView.backForwardList.currentItem
        guard !isPrivate, let url = committedURL, url.scheme == "http" || url.scheme == "https" else {
            currentVisit = nil
            return
        }
        currentVisit = (stores.history.recordVisit(url: url, title: ""), url)
    }

    /// Sites that change pages without loading (`history.pushState`) never start a load, so
    /// their visits are recorded when the address changes.
    private func pageChangedAddress(to url: URL) {
        let previous = committedURL
        committedURL = url
        let isSamePage = url.withoutFragment == previous?.withoutFragment
        if isSamePage || webView.backForwardList.currentItem === visitedItem {
            // A jump within the page, or the page tidying up its own address.
            currentVisit?.url = url
            return
        }
        reader.reset()
        guard currentVisit != nil else {
            // Private tabs keep no history, but the new page can be an article too.
            visitedItem = webView.backForwardList.currentItem
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                if let self, self.committedURL == url { await self.reader.check() }
            }
            return
        }
        // The title still belongs to the previous page, and usually changes a moment later.
        let id = stores.history.recordVisit(url: url, title: "")
        currentVisit = (id, url)
        visitedItem = webView.backForwardList.currentItem
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.currentVisit?.id == id else { return }
            Task { await self.reader.check() }
            stores.history.updateTitle(self.title, for: id)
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
        requestPermission(origin: SiteOrigin(origin), kinds: kinds) { allowed in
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
        requestPermission(origin: SiteOrigin(origin), kinds: [.location]) { allowed in
            decisionHandler(allowed ? .grant : .deny)
        }
    }
    #endif
}

/// Who asked to open a link in another app.
enum ExternalLinkSource: Equatable {
    /// The user typed or chose the address.
    case user
    /// A page. `host` is its site, when it has one.
    case page(host: String?, isClick: Bool)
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
    /// What was typed, when there is no such site and a search may be what was meant.
    private(set) var searchText: String?

    mutating func offerSearch(for text: String) { searchText = text }

    /// An error for a page HTTPS-Only upgraded from `upgradedFrom`, if any. The http page is only
    /// offered when the site is what failed, not when this device is offline.
    init(error: NSError, url: URL?, upgradedFrom httpURL: URL?) {
        self.init(error: error, url: url)
        // A wrong certificate can be the sign of someone in the network, and going on without
        // encryption is exactly what they would want.
        guard !Self.isWrongCertificate(error) else { return }
        let unreachable: Set<Int> = [
            NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed,
            NSURLErrorInternationalRoamingOff, NSURLErrorDataNotAllowed,
        ]
        if let httpURL, !(error.domain == NSURLErrorDomain && unreachable.contains(error.code)) {
            offerInsecure(httpURL)
        }
    }

    private static func isWrongCertificate(_ error: NSError) -> Bool {
        error.domain == NSURLErrorDomain && [
            NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
            NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid,
            NSURLErrorClientCertificateRejected, NSURLErrorClientCertificateRequired,
        ].contains(error.code)
    }

    /// For a page whose process ended again right after it was loaded again.
    init(endedPage url: URL) {
        self.url = url
        title = "This Page Keeps Stopping"
        message = "\(url.host ?? "This page") stopped working twice in a row. It may need more memory than is free, or have a problem of its own."
        isCertificateProblem = false
        code = 0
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
        isCertificateProblem = Self.isWrongCertificate(error)
            || (error.domain == NSURLErrorDomain && error.code == NSURLErrorSecureConnectionFailed)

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

extension URL {
    fileprivate var withoutFragment: String { absoluteString.components(separatedBy: "#")[0] }

    /// Whether two addresses are on one host, or one's host is part of the other's.
    func isSameSite(as other: URL) -> Bool {
        guard let a = host.map(BrowserSettings.siteKey), let b = other.host.map(BrowserSettings.siteKey) else { return false }
        return a == b || a.hasSuffix(".\(b)") || b.hasSuffix(".\(a)")
    }
}
