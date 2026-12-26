import Foundation
import UserNotifications
import WebKit

/// Web Notifications for WKWebView, which has no public API for them: a page script provides
/// `window.Notification`, and asks Capri, through a message handler, to request permission
/// and to post notifications through the system.
@MainActor
final class WebNotifications: NSObject {

    static let shared = WebNotifications()
    static let handlerName = "capriNotifications"

    /// Notification clicks go back to the tab that posted them.
    static let focusTabNotification = Notification.Name("CapriFocusTab")

    private var authorizationRequested = false

    /// Pages that showed a notification, so a click can reach them, by the page's notification id.
    private var owners: [String: Owner] = [:]

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    /// The page script, with every site's saved answer built in so `Notification.permission`
    /// is right as soon as the page starts. Private windows get no saved answers.
    static func userScript(for settings: BrowserSettings, isPrivate: Bool) -> WKUserScript {
        var map: [String: String] = [:]
        if settings.allowNotifications && !isPrivate {
            for site in settings.sites(with: .notifications) { map[site.origin.serialized] = site.decision.rawValue }
        }
        let decision = isPrivate ? settings.privateDecision(for: .notifications) : settings.defaultDecision(for: .notifications)
        let defaultValue = settings.allowNotifications ? decision.rawValue : "deny"
        let json = (try? String(data: JSONSerialization.data(withJSONObject: map), encoding: .utf8)) ?? "{}"
        let source = shimSource
            .replacingOccurrences(of: "__SITES__", with: json)
            .replacingOccurrences(of: "__DEFAULT__", with: defaultValue)
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    /// Takes back a notification, when the page that posted it asks to.
    func close(notificationID: String, from tab: BrowserTab) {
        guard let owner = owners[notificationID], owner.tab === tab else { return }
        owners[notificationID] = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [owner.systemIdentifier])
    }

    /// Drops what is kept for a closed tab. Private tabs also take their notifications with them.
    func forget(_ tab: BrowserTab) {
        let identifiers = owners.values.filter { $0.tab === tab }.map(\.systemIdentifier)
        owners = owners.filter { $0.value.tab != nil && $0.value.tab !== tab }
        if tab.isPrivate {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
        }
    }

    /// Posts a notification for a site that is allowed to send them.
    func post(title: String, body: String, tag: String?, host: String, id: String, isSilent: Bool, tab: BrowserTab) async -> Bool {
        let center = UNUserNotificationCenter.current()
        if !authorizationRequested {
            authorizationRequested = true
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        let content = UNMutableNotificationContent()
        content.title = title.isEmpty ? host : title
        content.subtitle = title.isEmpty ? "" : host
        content.body = body
        if !isSilent { content.sound = .default }
        content.threadIdentifier = host
        content.userInfo = Self.userInfo(id: id, page: tab.isPrivate ? nil : tab.committedURL)
        // A tag replaces an earlier notification with the same tag from the same site.
        let identifier = tag.map { "\(host)#\($0)" } ?? id
        do {
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
            owners[id] = Owner(tab: tab, systemIdentifier: identifier)
            return true
        } catch {
            return false
        }
    }

    /// What a notification carries: enough to find the page that posted it, or to open it again.
    static func userInfo(id: String, page: URL?) -> [String: String] {
        var info = ["notificationID": id]
        info["page"] = page?.absoluteString
        return info
    }

    static func page(in info: [String: String]) -> URL? {
        info["page"].flatMap(URL.init).flatMap { ["http", "https"].contains($0.scheme) ? $0 : nil }
    }

    /// Opens a page whose tab is gone; the app decides where.
    var onOpenPage: (@MainActor (URL) -> Void)?

    /// Goes back to the page a clicked notification came from.
    func open(_ info: [String: String]) {
        guard let id = info["notificationID"] else { return }
        guard let tab = owners[id]?.tab else {
            if let page = Self.page(in: info) { onOpenPage?(page) }
            return
        }
        NotificationCenter.default.post(name: Self.focusTabNotification, object: tab)
        let escaped = id.replacingOccurrences(of: "\"", with: "")
        tab.webView.evaluateJavaScript("window.__capriNotificationClicked && window.__capriNotificationClicked(\"\(escaped)\")")
    }

    // The page script. Runs in every frame before the page's own scripts.
    private static let shimSource = #"""
    (() => {
      if (window.__capriNotificationsInstalled) return;
      window.__capriNotificationsInstalled = true;
      const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.capriNotifications;
      if (!handler) return;
      const sites = __SITES__;
      const toWeb = (d) => d === "allow" ? "granted" : (d === "deny" ? "denied" : "default");
      let permission = window.isSecureContext ? toWeb(sites[location.origin] || "__DEFAULT__") : "denied";
      const live = new Map();

      class Notification extends EventTarget {
        constructor(title, options = {}) {
          super();
          if (arguments.length === 0) throw new TypeError("Notification requires a title");
          this.title = String(title);
          this.body = options.body ? String(options.body) : "";
          this.tag = options.tag ? String(options.tag) : "";
          this.icon = options.icon || "";
          this.data = options.data === undefined ? null : options.data;
          this.silent = !!options.silent;
          this.onclick = null; this.onshow = null; this.onerror = null; this.onclose = null;
          const id = (crypto.randomUUID && crypto.randomUUID()) || String(Math.random());
          this.__id = id;
          const fire = (type) => {
            const event = new Event(type);
            this.dispatchEvent(event);
            const fn = this["on" + type];
            if (typeof fn === "function") fn.call(this, event);
          };
          this.__fire = fire;
          if (permission !== "granted") { setTimeout(() => fire("error")); return; }
          live.set(id, this);
          handler.postMessage({ action: "show", id, title: this.title, body: this.body, tag: this.tag, silent: this.silent })
            .then((ok) => fire(ok ? "show" : "error"), () => fire("error"));
        }
        close() {
          if (!live.has(this.__id)) return;
          live.delete(this.__id);
          handler.postMessage({ action: "close", id: this.__id, tag: this.tag }).catch(() => {});
          this.__fire("close");
        }
        static get permission() { return permission; }
        static get maxActions() { return 0; }
        static requestPermission(callback) {
          const done = (result) => {
            permission = result;
            if (typeof callback === "function") callback(result);
            return result;
          };
          if (permission !== "default") return Promise.resolve(done(permission));
          // Like Safari, only a click or key press can bring up the prompt.
          const active = navigator.userActivation ? navigator.userActivation.isActive : true;
          if (!active) return Promise.resolve(done("default"));
          return handler.postMessage({ action: "request" }).then(done, () => done("default"));
        }
      }
      Object.defineProperty(window, "Notification", { value: Notification, writable: true, configurable: true });
      window.__capriNotificationClicked = (id) => {
        const n = live.get(id);
        if (n) { window.focus(); n.__fire("click"); }
      };

      // Keep the Permissions API in step with the shim.
      if (navigator.permissions && navigator.permissions.query) {
        const query = navigator.permissions.query.bind(navigator.permissions);
        navigator.permissions.query = (desc) => {
          if (desc && desc.name === "notifications") {
            const state = permission === "granted" ? "granted" : (permission === "denied" ? "denied" : "prompt");
            return Promise.resolve({ name: "notifications", state, onchange: null,
              addEventListener() {}, removeEventListener() {}, dispatchEvent() { return false; } });
          }
          return query(desc);
        };
      }
    })();
    """#
}

private struct Owner {
    weak var tab: BrowserTab?
    /// What the system knows the notification by.
    let systemIdentifier: String
}

extension WebNotifications: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo as? [String: String] ?? [:]
        await MainActor.run { self.open(info) }
    }
}
